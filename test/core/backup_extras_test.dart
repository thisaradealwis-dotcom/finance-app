import 'package:finance_app/core/backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('carries sender choices and settings files through the text', () {
    final rows = [
      {'sender_key': 'bank', 'display_name': 'Bank', 'status': 'approved', 'updated_at': 1}
    ];
    final made = Backup([], [], const [], const [], const [], {'sms_sources': rows})
        .withFiles({'email_senders.json': '{}'});
    final read = Backup.decode(made.encode());
    expect(read.extras['sms_sources'], rows);
    expect(read.files, {'email_senders.json': '{}'});
  });

  test('still reads a backup without them', () {
    final read = Backup.decode(Backup([], []).encode());
    expect(read.extras, isEmpty);
    expect(read.files, isEmpty);
  });
}
