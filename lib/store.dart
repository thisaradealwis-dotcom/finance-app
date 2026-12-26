import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'entry.dart';

/// Saves records and bill photos on this phone.
class Store {
  Store._(this._db, this.billDir);

  final Database _db;
  final Directory billDir;

  static Future<Store> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'finance.db'),
      version: 2,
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
        await _createIndexes(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // Version 1 already contains all fields. Add indexes only; never
        // rebuild or discard the user's existing financial records.
        if (oldVersion < 2) await _createIndexes(db);
      },
    );
    final docs = await getApplicationDocumentsDirectory();
    final billDir = Directory(p.join(docs.path, 'bills'));
    await billDir.create(recursive: true);
    return Store._(db, billDir);
  }

  static Future<void> _createIndexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_month '
      'ON entries(deleted, date, updated_at)',
    );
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
