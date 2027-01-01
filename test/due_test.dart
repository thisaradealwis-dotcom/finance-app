import 'package:finance_app/bills/models/due.dart';
import 'package:finance_app/records/models/entry.dart';
import 'package:finance_app/records/export/export.dart';
import 'package:finance_app/inbox/sms/sms.dart';
import 'package:flutter_test/flutter_test.dart';

Entry entry(String id, {String note = '', String date = '2030-01-05'}) => Entry(
      id: id,
      isIncome: false,
      amountCents: 25000,
      category: 'Food',
      date: date,
      note: note,
      updatedAt: 1,
    );

void main() {
  test('plans reminders 3 days, 1 day and 0 days before, only for unpaid bills', () {
    final bill = Due(id: 'r1', title: 'Card', amountCents: 500, date: DateTime(2027, 1, 2), updatedAt: 1);
    final paid = Due(id: 'r2', title: 'Old', amountCents: 500, date: DateTime(2027, 1, 2), paid: true, updatedAt: 1);
    final plan = reminderPlan([bill, paid]);
    expect([for (final r in plan) r['millis']], [
      DateTime(2026, 12, 30, 9).millisecondsSinceEpoch,
      DateTime(2027, 1, 1, 9).millisecondsSinceEpoch,
      DateTime(2027, 1, 2, 9).millisecondsSinceEpoch,
    ]);
    expect(plan.first['key'], 'r1|3|2027-01-02|500');
  });

  test('counts days to a due date and survives saving', () {
    final due = Due(id: 'd', title: 't', amountCents: 5, date: DateTime(2030, 1, 10), updatedAt: 1);
    expect(due.daysLeft(DateTime(2030, 1, 8, 23)), 2);
    expect(due.daysLeft(DateTime(2030, 1, 11)), -1);
    expect(Due.fromMap(due.toMap()).toMap(), due.toMap());
  });

  test('exports CSV oldest first with safe text', () {
    final csv = toCsv([
      entry('b', note: '=1+1', date: '2030-02-01'),
      entry('a', note: 'say "hi", ok'),
    ]).split('\n');
    expect(csv[1], '2030-01-05,Expense,"Food",250.00,0.00,"say ""hi"", ok",No');
    expect(csv[2], contains('"\'=1+1"'));
  });

  test('flags a likely repeat but not a second purchase by SMS', () {
    final date = DateTime(2030, 1, 5, 12);
    bool repeated(Entry existing) =>
        looksRepeated(25000, date, 'SHOP', [existing]);
    expect(repeated(entry('typed-by-hand')), isTrue);
    expect(repeated(entry('sms-1', note: 'SHOP')), isFalse);
    expect(repeated(entry('sms-1', note: 'Electricity bill')), isTrue);
    expect(repeated(entry('typed', date: '2030-01-09')), isFalse);
  });
}
