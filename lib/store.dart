import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'backup.dart';
import 'due.dart';
import 'entry.dart';
import 'matching.dart';

/// Local-first SQLite store. Every write that affects multiple records is
/// committed in a single SQLite transaction.
class Store {
  Store._(this._db, this.billDir);

  /// Creates a store around an already-open database for integration tests.
  Store.testing(Database database, Directory billDirectory)
      : this._(database, billDirectory);

  final Database _db;
  final Directory billDir;

  static Future<Store> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'finance.db'),
      version: 4,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            is_income INTEGER NOT NULL CHECK (is_income IN (0, 1)),
            amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
            category TEXT NOT NULL,
            date TEXT NOT NULL,
            note TEXT NOT NULL,
            tax_cents INTEGER NOT NULL DEFAULT 0 CHECK (tax_cents >= 0),
            bill_file TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
          )
        ''');
        await _addDuesAndIndex(db);
        await addLinks(db);
      },
      // Version 2 existed in two builds, only one of which created dues.
      // IF NOT EXISTS makes this migration safe for both layouts.
      // Only adds what is missing. Existing records are never touched.
      onUpgrade: (db, _, __) async {
        await _addDuesAndIndex(db);
        await addLinks(db);
      },
    );
    try {
      final docs = await getApplicationDocumentsDirectory();
      final billDir = Directory(p.join(docs.path, 'bills'));
      await billDir.create(recursive: true);
      return Store._(db, billDir);
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  static Future<void> _addDuesAndIndex(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dues (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        amount_cents INTEGER NOT NULL,
        date TEXT NOT NULL,
        minimum_cents INTEGER,
        paid INTEGER NOT NULL,
        deleted INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_month '
      'ON entries(deleted, date, updated_at)',
    );
  }

  /// Statement lines already handled.
  static Future<void> addLinks(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS links (
        id TEXT PRIMARY KEY,
        account TEXT NOT NULL,
        date TEXT NOT NULL,
        description TEXT NOT NULL,
        amount_cents INTEGER NOT NULL,
        money_in INTEGER NOT NULL,
        ref TEXT NOT NULL,
        status TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  /// All statement lines, newest first.
  Future<List<Link>> links() async {
    final rows = await _db.query('links', orderBy: 'date DESC, id');
    return rows.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList();
  }

  /// Saves one statement import: all of it, or nothing.
  Future<void> applyImport(ImportPlan plan) async {
    for (final entry in plan.records) {
      _validateEntry(entry);
    }
    await _db.transaction((txn) async {
      for (final entry in plan.records) {
        await txn.insert('entries', entry.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final link in plan.links) {
        await txn.insert('links', link.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final link in plan.updates) {
        await txn.insert('links', link.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  /// Stores the user's answer for a line, with the new record if there is one.
  Future<void> saveLink(Link link, {Entry? add}) async {
    if (add != null) await save(add);
    await _db.insert('links', link.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Takes back what was decided for a line. A record the import made is
  /// removed; a record the user made is kept.
  Future<void> undoLink(Link link) async {
    if (link.entryId == link.id) await delete(link.id);
    await saveLink(link.change('ask'));
  }

  void _validateEntry(Entry entry) {
    if (entry.id.trim().isEmpty) throw ArgumentError('Record ID is required');
    if (entry.amountCents <= 0) {
      throw ArgumentError('Amount must be greater than zero');
    }
    if (entry.category.trim().isEmpty) {
      throw ArgumentError('Category is required');
    }
    if (!isValidEntryDate(entry.date)) {
      throw ArgumentError.value(entry.date, 'date', 'Expected a valid YYYY-MM-DD date');
    }
    if (entry.taxCents < 0 ||
        (!entry.isIncome && entry.taxCents != 0) ||
        (entry.isIncome && entry.taxCents > entry.amountCents)) {
      throw ArgumentError('Tax must be between zero and income amount');
    }
    if (entry.updatedAt < 0) {
      throw ArgumentError('Record update timestamp cannot be negative');
    }
    if (entry.billFile.isNotEmpty &&
        (!RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(entry.billFile) ||
            entry.billFile.contains('..'))) {
      throw ArgumentError('Invalid bill attachment name');
    }
  }

  void _validateDue(Due due) {
    if (due.id.trim().isEmpty || due.title.trim().isEmpty) {
      throw ArgumentError('Bill name and ID are required');
    }
    if (due.amountCents <= 0) {
      throw ArgumentError('Bill amount must be greater than zero');
    }
    if (due.minimumCents != null &&
        (due.minimumCents! < 0 || due.minimumCents! > due.amountCents)) {
      throw ArgumentError('Minimum payment must be between zero and the bill amount');
    }
    if (!isValidEntryDate(formatDate(due.date)) || due.updatedAt < 0) {
      throw ArgumentError('Bill date or update timestamp is invalid');
    }
  }

  /// Unpaid bills, earliest first.
  Future<List<Due>> unpaidDues() async {
    final rows = await _db.query(
      'dues',
      where: 'paid = 0 AND deleted = 0',
      orderBy: 'date',
    );
    return rows.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<void> saveDue(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'dues',
        columns: ['updated_at'],
        where: 'id = ?',
        whereArgs: [due.id],
        limit: 1,
      );
      final row = due.toMap();
      if (rows.isNotEmpty) {
        final previous = rows.first['updated_at'] as int;
        if ((row['updated_at'] as int) <= previous) {
          row['updated_at'] = previous + 1;
        }
      }
      await txn.insert('dues', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Keeps what the user already did with a bill that is read again.
  Future<void> addDueIfNew(Due due) async {
    _validateDue(due);
    await _db.insert('dues', due.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Reads both tables in one transaction for a consistent backup snapshot.
  Future<Backup> backup() => _db.transaction((txn) async {
        final entries = await txn.query('entries');
        final dues = await txn.query('dues');
        final links = await txn.query('links');
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
          links.map((row) => Link.fromMap(Map<String, Object?>.from(row))).toList(),
        );
      });

  /// Merges a validated backup atomically. Newer local rows always win.
  Future<int> restore(Backup backup) {
    for (final entry in backup.entries) {
      _validateEntry(entry);
    }
    for (final due in backup.dues) {
      _validateDue(due);
    }
    if (backup.entries.map((e) => e.id).toSet().length != backup.entries.length ||
        backup.dues.map((d) => d.id).toSet().length != backup.dues.length) {
      throw ArgumentError('Backup contains duplicate record IDs');
    }

    return _db.transaction((txn) async {
      var changed = 0;

      Future<void> merge(String table, Map<String, Object?> row) async {
        final old = await txn.query(
          table,
          where: 'id = ?',
          whereArgs: [row['id']],
          limit: 1,
        );
        if (old.isNotEmpty) {
          final oldRow = Map<String, Object?>.from(old.first);
          final oldTime = oldRow['updated_at'] as int;
          final newTime = row['updated_at'] as int;
          if (oldTime > newTime) return;
          if (oldTime == newTime) {
            final identical = row.keys.every((key) => oldRow[key] == row[key]);
            if (!identical) {
              throw StateError(
                'Backup conflicts with a local record updated at the same time.',
              );
            }
            return;
          }
        }
        await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
        changed++;
      }

      for (final entry in backup.entries) {
        await merge('entries', entry.toMap());
      }
      for (final due in backup.dues) {
        await merge('dues', due.toMap());
      }
      for (final link in backup.links) {
        await merge('links', link.toMap());
      }
      return changed;
    });
  }

  /// Records for one month, newest first. [month] must be YYYY-MM.
  Future<List<Entry>> month(String month) async {
    if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected a valid YYYY-MM month');
    }
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0 AND date LIKE ?',
      whereArgs: ['$month-%'],
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  Future<List<Entry>> all() async {
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0',
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList();
  }

  /// Includes deleted IDs so an imported SMS cannot resurrect a deleted item.
  Future<Set<String>> allIds() async {
    final rows = await _db.query('entries', columns: ['id']);
    return rows.map((row) => row['id'] as String).toSet();
  }

  Future<void> save(Entry entry) async {
    _validateEntry(entry);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'entries',
        columns: ['updated_at'],
        where: 'id = ?',
        whereArgs: [entry.id],
        limit: 1,
      );
      final row = entry.toMap();
      if (rows.isNotEmpty) {
        final previous = rows.first['updated_at'] as int;
        if ((row['updated_at'] as int) <= previous) {
          row['updated_at'] = previous + 1;
        }
      }
      await txn.insert('entries', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Inserts a batch of new transactions atomically. Existing IDs are ignored,
  /// so re-running the same SMS import is safe and does not duplicate records.
  Future<int> saveNewEntries(List<Entry> entries) {
    final ids = <String>{};
    for (final entry in entries) {
      _validateEntry(entry);
      if (!ids.add(entry.id)) {
        throw ArgumentError('Duplicate record ID in import batch');
      }
    }
    return _db.transaction((txn) async {
      var inserted = 0;
      for (final entry in entries) {
        final rowId = await txn.insert(
          'entries',
          entry.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (rowId > 0) inserted++;
      }
      return inserted;
    });
  }

  Future<void> delete(String id) async {
    if (id.trim().isEmpty) throw ArgumentError('Record ID is required');
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'entries',
        columns: ['updated_at', 'deleted'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['deleted'] == 1) return;
      final previous = rows.first['updated_at'] as int;
      final now = DateTime.now().millisecondsSinceEpoch;
      await txn.update(
        'entries',
        {'deleted': 1, 'updated_at': now > previous ? now : previous + 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  File billFile(String name) {
    if (name.isEmpty ||
        p.basename(name) != name ||
        name.contains('..') ||
        !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(name)) {
      throw ArgumentError('Invalid bill attachment name');
    }
    return File(p.join(billDir.path, name));
  }

  Future<String> keepBill(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Selected bill photo no longer exists', sourcePath);
    }
    final extension = p.extension(sourcePath).toLowerCase();
    final safeExtension = RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(extension)
        ? extension
        : '.img';
    final name = '${newId()}$safeExtension';
    await source.copy(billFile(name).path);
    return name;
  }

  Future<void> removeBill(String name) async {
    if (name.isEmpty) return;
    final file = billFile(name);
    if (await file.exists()) await file.delete();
  }

  Future<void> close() => _db.close();
}
