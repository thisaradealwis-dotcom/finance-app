import 'dart:convert';

import 'package:finance_app/core/backup.dart';
import 'package:finance_app/bills/models/due.dart';
import 'package:finance_app/records/models/entry.dart';
import 'package:finance_app/records/export/export.dart';
import 'package:finance_app/inbox/sms/sms.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads amounts exactly', () {
    expect(parseCents('1,250.50'), 125050);
    expect(parseCents('0.1'), 10);
    expect(parseCents('300'), 30000);
    expect(parseCents('12.345'), isNull);
    expect(parseCents('-5'), isNull);
    expect(parseCents('abc'), isNull);
    expect(parseCents(''), isNull);
  });

  test('writes amounts with separators', () {
    expect(formatCents(125050), '1,250.50');
    expect(formatCents(-100000000), '-1,000,000.00');
    expect(formatCents(5), '0.05');
  });

  test('validates calendar dates strictly', () {
    expect(isValidEntryDate('2026-12-26'), isTrue);
    expect(isValidEntryDate('2026-02-29'), isFalse);
    expect(isValidEntryDate('2024-02-29'), isTrue);
    expect(isValidEntryDate('2026-13-01'), isFalse);
    expect(isValidEntryDate('26-12-2026'), isFalse);
  });

  test('keeps every field when saved and read back', () {
    final entry = Entry(
      id: 'a',
      isIncome: true,
      amountCents: 100,
      category: 'Salary',
      date: '2026-12-26',
      note: 'n',
      taxCents: 10,
      billFile: 'b.jpg',
      updatedAt: 1,
    );
    expect(Entry.fromMap(entry.toMap()).toMap(), entry.toMap());
  });

  test('calculates bill days remaining without time-of-day errors', () {
    final due = Due(
      id: 'bill-1',
      title: 'Electricity',
      amountCents: 10000,
      date: DateTime(2026, 12, 27, 23, 59),
      updatedAt: 1,
    );
    expect(due.daysLeft(DateTime(2026, 12, 26, 0, 1)), 1);
    expect(due.daysLeft(DateTime(2026, 12, 27, 23, 59)), 0);
    expect(due.daysLeft(DateTime(2026, 12, 28)), -1);
  });

  test('backup round-trip preserves transactions, bills and deletion flags', () {
    final entry = Entry(
      id: 'entry-1',
      isIncome: false,
      amountCents: 125050,
      category: 'Food',
      date: '2026-12-26',
      note: 'Groceries',
      updatedAt: 100,
      deleted: true,
    );
    final due = Due(
      id: 'due-1',
      title: 'Card payment',
      amountCents: 500000,
      date: DateTime(2027, 1, 10),
      minimumCents: 25000,
      updatedAt: 101,
    );
    final restored = Backup.decode(Backup([entry], [due]).encode());
    expect(restored.entries.single.toMap(), entry.toMap());
    expect(restored.dues.single.toMap(), due.toMap());
  });

  test('backup rejects duplicate transaction IDs', () {
    final entry = Entry(
      id: 'duplicate',
      isIncome: false,
      amountCents: 100,
      category: 'Food',
      date: '2026-12-26',
      updatedAt: 1,
    );
    final data = jsonDecode(Backup([entry, entry], []).encode());
    expect(() => Backup.decode(jsonEncode(data)), throwsFormatException);
  });

  test('CSV escapes commas and prevents spreadsheet formulas', () {
    final entry = Entry(
      id: 'csv-1',
      isIncome: false,
      amountCents: 1000,
      category: '=HYPERLINK("https://bad.example")',
      date: '2026-12-26',
      note: 'Shop, branch 2',
      updatedAt: 1,
    );
    final csv = toCsv([entry]);
    expect(csv, contains("'=HYPERLINK"));
    expect(csv, contains('"Shop, branch 2"'));
    expect(csv, contains('Date,Type,Category,Amount LKR'));
  });

  test('masks message references while preserving the money amount', () {
    expect(mask('Paid Rs. 1,250.50 using card 1234 5678 9012 3456'),
        contains('Rs. 1,250.50'));
    expect(mask('Paid Rs. 1,250.50 using card 1234 5678 9012 3456'),
        isNot(contains('1234 5678 9012 3456')));
    expect(mask('Visit https://example.com/pay'), contains('[link]'));
  });

  test('does not classify OTP messages as payment messages', () {
    expect(isMoneyMessage('BANK', 'OTP 123456 to approve payment Rs. 500'), isFalse);
  });

  test('rejects impossible credit-card due dates', () {
    final sms = Sms(
      'COMBANK',
      'Billing Summary of Credit Card Total Outstanding Amount - Rs. 10,000.00 '
          'Minimum Due - Rs. 500.00 Due Date - 31.02.2026',
      DateTime(2026, 2, 1),
    );
    expect(readDue(sms), isNull);
  });

  test('reads a valid ComBank credit-card due date and minimum', () {
    final sms = Sms(
      'COMBANK',
      'Billing Summary of Credit Card Total Outstanding Amount - Rs. 10,000.00 '
          'Minimum Due - Rs. 500.00 Due Date - 28.02.2027',
      DateTime(2026, 12, 26),
    );
    final due = readDue(sms);
    expect(due, isNotNull);
    expect(due!.amountCents, 1000000);
    expect(due.minimumCents, 50000);
    expect(formatDate(due.date), '2027-02-28');
  });

  test('backup rejects fractional money values instead of truncating them', () {
    final entry = Entry(
      id: 'strict-money',
      isIncome: false,
      amountCents: 1250,
      category: 'Food',
      date: '2026-12-26',
      updatedAt: 1,
    );
    final data = jsonDecode(Backup([entry], []).encode()) as Map<String, dynamic>;
    (data['entries'] as List).first['amount_cents'] = 1250.75;
    expect(() => Backup.decode(jsonEncode(data)), throwsFormatException);
  });

  test('backup rejects invalid boolean flags', () {
    final entry = Entry(
      id: 'strict-flag',
      isIncome: false,
      amountCents: 1250,
      category: 'Food',
      date: '2026-12-26',
      updatedAt: 1,
    );
    final data = jsonDecode(Backup([entry], []).encode()) as Map<String, dynamic>;
    (data['entries'] as List).first['deleted'] = 2;
    expect(() => Backup.decode(jsonEncode(data)), throwsFormatException);
  });

  test('SMS transaction IDs remain deterministic for safe retries', () {
    final sms = Sms('SAMPCC', 'Auth Pmt Rs. 250.00 at TEST SHOP Avl Bal', DateTime(2026, 12, 26));
    final first = Payment(sms, 25000, 'TEST SHOP', 'Other');
    final second = Payment(sms, 25000, 'TEST SHOP', 'Other');
    expect(first.id, second.id);
  });

  test('future-dated bill messages are not imported', () {
    final sms = Sms(
      'COMBANK',
      'Billing Summary of Credit Card Total Outstanding Amount - Rs. 10,000.00 '
          'Minimum Due - Rs. 500.00 Due Date - 28.02.2027',
      DateTime.now().add(const Duration(days: 2)),
    );
    expect(readDue(sms), isNull);
  });

  test('samples handles invalid limits safely', () {
    expect(samples([Sms('BANK', 'Rs. 100', DateTime(2026))], perSender: 0), isEmpty);
  });
}
