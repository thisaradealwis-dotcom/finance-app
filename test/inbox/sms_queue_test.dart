import 'dart:io';

import 'package:finance_app/inbox/sms/sms_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  const table = 'CREATE TABLE sms_pending (id TEXT PRIMARY KEY, sender TEXT, body TEXT, '
      'received_at INTEGER, processed INTEGER NOT NULL DEFAULT 0)';
  Map<String, Object?> row(String id, int processed) =>
      {'id': id, 'sender': 's', 'body': 'b', 'received_at': 1, 'processed': processed};

  test('queued messages move in once and keep a reviewed mark', () async {
    final folder = await Directory.systemTemp.createTemp('queue');
    final path = '${folder.path}/sms_queue.db';
    final options = OpenDatabaseOptions(singleInstance: false);
    final queue = await databaseFactoryFfi.openDatabase(path, options: options);
    await queue.execute(table);
    await queue.insert('sms_pending', row('old', 0));
    await queue.insert('sms_pending', row('new', 0));
    await queue.close();
    final main = await databaseFactoryFfi.openDatabase('${folder.path}/main.db', options: options);
    await main.execute(table);
    await main.insert('sms_pending', row('old', 1));

    await drainSmsQueue(main, path,
        open: (p) => databaseFactoryFfi.openDatabase(p, options: options));

    final rows = await main.query('sms_pending', orderBy: 'id');
    expect([for (final r in rows) '${r['id']}${r['processed']}'], ['new0', 'old1']);
    final left = await databaseFactoryFfi.openDatabase(path, options: options);
    expect(await left.query('sms_pending'), isEmpty);
    await left.close();
    await main.close();
    await folder.delete(recursive: true);
  });
}
