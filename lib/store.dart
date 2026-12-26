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
      version: 1,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE entries (
          id TEXT PRIMARY KEY,
          is_income INTEGER NOT NULL,
          amount_cents INTEGER NOT NULL,
          category TEXT NOT NULL,
          date TEXT NOT NULL,
          note TEXT NOT NULL,
          tax_cents INTEGER NOT NULL,
          bill_file TEXT NOT NULL,
          updated_at INTEGER NOT NULL,
          deleted INTEGER NOT NULL
        )
      '''),
    );
    final docs = await getApplicationDocumentsDirectory();
    final billDir = Directory(p.join(docs.path, 'bills'));
    await billDir.create(recursive: true);
    return Store._(db, billDir);
  }

  /// Records for one month, newest first. [month] is YYYY-MM.
  Future<List<Entry>> month(String month) async {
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
    final rows = await _db.query('entries', where: 'deleted = 0');
    return rows.map(Entry.fromMap).toList();
  }

  /// Ids of all records, including deleted ones, so they do not come back.
  Future<Set<String>> allIds() async {
    final rows = await _db.query('entries', columns: ['id']);
    return rows.map((r) => r['id'] as String).toSet();
  }

  Future<void> save(Entry entry) => _db.insert(
        'entries',
        entry.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  /// Marks a record as deleted, so the other phone can learn about it later.
  Future<void> delete(String id) => _db.update(
        'entries',
        {'deleted': 1, 'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [id],
      );

  File billFile(String name) => File(p.join(billDir.path, name));

  /// Copies a picked photo into the app and returns its file name.
  Future<String> keepBill(String sourcePath) async {
    final name = '${newId()}.jpg';
    await File(sourcePath).copy(billFile(name).path);
    return name;
  }
}
