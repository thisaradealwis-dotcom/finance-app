import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'backup.dart';
import 'due.dart';
import 'entry.dart';

/// Saves records and bill photos on this phone.
class Store {
  Store._(this._db, this.billDir);

  final Database _db;
  final Directory billDir;

  static Future<Store> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'finance.db'),
      version: 3,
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
      },
      // Version 2 was used by two different builds, only one of which had the
      // dues table. Add whatever is missing and never touch existing records.
      onUpgrade: (db, _, __) => _addDuesAndIndex(db),
    );
    final docs = await getApplicationDocumentsDirectory();
    final billDir = Directory(p.join(docs.path, 'bills'));
    await billDir.create(recursive: true);
    return Store._(db, billDir);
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

  /// Unpaid bills, earliest first.
  Future<List<Due>> unpaidDues() async {
    final rows = await _db.query('dues', where: 'paid = 0 AND deleted = 0', orderBy: 'date');
    return rows.map(Due.fromMap).toList();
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

  

  /// Refreshes a bill from a newer statement without undoing a user's
  /// paid/deleted decision. This fixes stale balances when a statement is
  /// re-read for the same due date.
  Future<void> refreshDueFromSms(Due due) {
    _validateDue(due);
    return _db.transaction((txn) async {
        final rows = await txn.query(
          'dues',
          where: 'id = ?',
          whereArgs: [due.id],
          limit: 1,
        );
        if (rows.isEmpty) {
          await txn.insert('dues', due.toMap());
          return;
        }
        final old = Due.fromMap(Map<String, Object?>.from(rows.first));
        if (old.paid || old.deleted || due.updatedAt <= old.updatedAt) return;
        await txn.update(
          'dues',
          Due(
            id: due.id,
            title: due.title,
            amountCents: due.amountCents,
            date: due.date,
            minimumCents: due.minimumCents,
            paid: old.paid,
            deleted: old.deleted,
            updatedAt: due.updatedAt,
          ).toMap(),
          where: 'id = ?',
          whereArgs: [due.id],
        );
      });
  }

  /// Everything, including deleted rows, so a backup carries deletions too.
  Future<Backup> backup() => _db.transaction((txn) async {
        // Read both tables in one transaction so a backup cannot combine
        // records from two different points in time.
        final entries = await txn.query('entries');
        final dues = await txn.query('dues');
        return Backup(
          entries.map((row) => Entry.fromMap(Map<String, Object?>.from(row))).toList(),
          dues.map((row) => Due.fromMap(Map<String, Object?>.from(row))).toList(),
        );
      });

  /// Adds rows that are missing and replaces older ones. Returns how many
  /// rows changed. All or nothing.
  Future<int> restore(Backup backup) {
    // Validate even when Backup was constructed in memory rather than decoded
    // from JSON. This keeps the database boundary as the final trust boundary.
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
          table, where: 'id = ?', whereArgs: [row['id']], limit: 1,
        );
        if (old.isNotEmpty) {
          final oldRow = Map<String, Object?>.from(old.first);
          final oldUpdatedAt = oldRow['updated_at'] as int;
          final newUpdatedAt = row['updated_at'] as int;
          if (oldUpdatedAt > newUpdatedAt) return;
          if (oldUpdatedAt == newUpdatedAt) {
            final same = row.keys.every((key) => oldRow[key] == row[key]);
            if (!same) {
              throw StateError('Backup conflicts with a local record updated at the same time');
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
      return changed;
    });
  }

  /// Records for one month, newest first. [month] is YYYY-MM.
  Future<List<Entry>> month(String month) async {
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected YYYY-MM');
    }
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0 AND date LIKE ?',
      whereArgs: ['$month-%'],
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map(Entry.fromMap).toList();
  }

  /// Every record that has not been deleted.
  Future<List<Entry>> all() async {
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0',
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map(Entry.fromMap).toList();
  }

  /// Ids of all records, including deleted ones, so they do not come back.
  Future<Set<String>> allIds() async {
    final rows = await _db.query('entries', columns: ['id']);
    return rows.map((r) => r['id'] as String).toSet();
  }

  Future<void> save(Entry entry) async {
    _validateEntry(entry);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'entries', columns: ['updated_at'], where: 'id = ?', whereArgs: [entry.id], limit: 1,
      );
      final row = entry.toMap();
      if (rows.isNotEmpty) {
        final oldUpdatedAt = rows.first['updated_at'] as int;
        if ((row['updated_at'] as int) <= oldUpdatedAt) {
          row['updated_at'] = oldUpdatedAt + 1;
        }
      }
      await txn.insert('entries', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Atomically inserts a batch of newly detected transactions.
  /// Existing IDs are ignored, making retries safe and preventing partial imports.
  Future<int> saveNewEntries(List<Entry> entries) async {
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
        final count = await txn.insert(
          'entries',
          entry.toMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (count > 0) inserted++;
      }
      return inserted;
    });
  }

  /// Marks a record as deleted, so the other phone can learn about it later.
  Future<void> delete(String id) async {
    if (id.trim().isEmpty) throw ArgumentError('Record ID is required');
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'entries', columns: ['updated_at', 'deleted'],
        where: 'id = ?', whereArgs: [id], limit: 1,
      );
      if (rows.isEmpty || rows.first['deleted'] == 1) return;
      final oldUpdatedAt = rows.first['updated_at'] as int;
      final now = DateTime.now().millisecondsSinceEpoch;
      await txn.update(
        'entries',
        {'deleted': 1, 'updated_at': now > oldUpdatedAt ? now : oldUpdatedAt + 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  File billFile(String name) {
    if (p.basename(name) != name || name.contains('..')) {
      throw ArgumentError('Invalid bill attachment name');
    }
    return File(p.join(billDir.path, name));
  }

  /// Copies a picked photo into app storage and returns its safe file name.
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
).hasMatch(entry.billFile) ||
            entry.billFile.contains('..'))) {
      throw ArgumentError('Invalid bill attachment name');
    }
  }

  Future<void> saveDue(Due due) async {
    _validateDue(due);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'dues', columns: ['updated_at'], where: 'id = ?', whereArgs: [due.id], limit: 1,
      );
      final row = due.toMap();
      if (rows.isNotEmpty) {
        final oldUpdatedAt = rows.first['updated_at'] as int;
        if ((row['updated_at'] as int) <= oldUpdatedAt) {
          row['updated_at'] = oldUpdatedAt + 1;
        }
      }
      await txn.insert('dues', row, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Refreshes a bill from a newer statement without undoing a user's
  /// paid/deleted decision. This fixes stale balances when a statement is
  /// re-read for the same due date.
  Future<void> refreshDueFromSms(Due due) => _db.transaction((txn) async {
        final rows = await txn.query(
          'dues',
          where: 'id = ?',
          whereArgs: [due.id],
          limit: 1,
        );
        if (rows.isEmpty) {
          await txn.insert('dues', due.toMap());
          return;
        }
        final old = Due.fromMap(Map<String, Object?>.from(rows.first));
        if (old.paid || old.deleted || due.updatedAt <= old.updatedAt) return;
        await txn.update(
          'dues',
          Due(
            id: due.id,
            title: due.title,
            amountCents: due.amountCents,
            date: due.date,
            minimumCents: due.minimumCents,
            paid: old.paid,
            deleted: old.deleted,
            updatedAt: due.updatedAt,
          ).toMap(),
          where: 'id = ?',
          whereArgs: [due.id],
        );
      });

  /// Everything, including deleted rows, so a backup carries deletions too.
  Future<Backup> backup() async => Backup(
        (await _db.query('entries')).map(Entry.fromMap).toList(),
        (await _db.query('dues')).map(Due.fromMap).toList(),
      );

  /// Adds rows that are missing and replaces older ones. Returns how many
  /// rows changed. All or nothing.
  Future<int> restore(Backup backup) => _db.transaction((txn) async {
        var changed = 0;
        Future<void> merge(String table, Map<String, Object?> row) async {
          final old = await txn.query(table,
              columns: ['updated_at'], where: 'id = ?', whereArgs: [row['id']]);
          if (old.isNotEmpty &&
              (old.first['updated_at'] as int) >= (row['updated_at'] as int)) {
            return;
          }
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
          changed++;
        }

        for (final e in backup.entries) {
          await merge('entries', e.toMap());
        }
        for (final d in backup.dues) {
          await merge('dues', d.toMap());
        }
        return changed;
      });

  /// Records for one month, newest first. [month] is YYYY-MM.
  Future<List<Entry>> month(String month) async {
    if (!RegExp(r'^\d{4}-\d{2}$').hasMatch(month)) {
      throw ArgumentError.value(month, 'month', 'Expected YYYY-MM');
    }
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0 AND date LIKE ?',
      whereArgs: ['$month-%'],
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map(Entry.fromMap).toList();
  }

  /// Every record that has not been deleted.
  Future<List<Entry>> all() async {
    final rows = await _db.query(
      'entries',
      where: 'deleted = 0',
      orderBy: 'date DESC, updated_at DESC',
    );
    return rows.map(Entry.fromMap).toList();
  }

  /// Ids of all records, including deleted ones, so they do not come back.
  Future<Set<String>> allIds() async {
    final rows = await _db.query('entries', columns: ['id']);
    return rows.map((r) => r['id'] as String).toSet();
  }

  Future<void> save(Entry entry) async {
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
    if (entry.billFile.isNotEmpty &&
        (p.basename(entry.billFile) != entry.billFile ||
            entry.billFile.contains('..'))) {
      throw ArgumentError('Invalid bill attachment name');
    }
    await _db.insert(
      'entries',
      entry.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Marks a record as deleted, so the other phone can learn about it later.
  Future<void> delete(String id) async {
    await _db.update(
      'entries',
      {'deleted': 1, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  File billFile(String name) {
    if (p.basename(name) != name || name.contains('..')) {
      throw ArgumentError('Invalid bill attachment name');
    }
    return File(p.join(billDir.path, name));
  }

  /// Copies a picked photo into app storage and returns its safe file name.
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
