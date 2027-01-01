import 'package:finance_app/core/backup.dart';
import 'package:finance_app/bills/models/due.dart';
import 'package:finance_app/records/models/entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a backup is old after seven days or when there is none', () {
    final now = DateTime(2026, 12, 27);
    int ago(int days) => now.subtract(Duration(days: days)).millisecondsSinceEpoch;
    expect(backupIsOld(0, now), isTrue);
    expect(backupIsOld(ago(6), now), isFalse);
    expect(backupIsOld(ago(8), now), isTrue);
  });

  // Made-up data.
  final entry = Entry(
    id: 'a',
    isIncome: true,
    amountCents: 100000,
    category: 'Salary',
    date: '2026-01-31',
    note: 'quote " and, comma',
    taxCents: 500,
    updatedAt: 7,
  );
  final due = Due(id: 'd', title: 'Lease', amountCents: 5000, date: DateTime(2026, 2, 5), updatedAt: 3);

  test('a backup reads back exactly', () {
    final copy = Backup.decode(Backup([entry], [due]).encode());
    expect(copy.entries.single.toMap(), entry.toMap());
    expect(copy.dues.single.toMap(), due.toMap());
  });

  test('rejects cut off, foreign or damaged text', () {
    final text = Backup([entry], [due]).encode();
    for (final wrong in [
      '',
      'hello',
      '[]',
      text.substring(0, text.length - 5),
      text.replaceFirst('100000', '-1'),
      text.replaceFirst('2026-01-31', '2026-02-31'),
      text.replaceFirst('"a"', '5'),
    ]) {
      expect(() => Backup.decode(wrong), throwsFormatException, reason: wrong);
    }
  });
}
