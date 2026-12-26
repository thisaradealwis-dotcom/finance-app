import 'package:finance_app/due.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/export.dart';
import 'package:finance_app/sms.dart';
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
