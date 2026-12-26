import 'package:finance_app/entry.dart';
import 'package:finance_app/sms.dart';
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

  test('samples handles invalid limits safely', () {
    expect(samples([Sms('BANK', 'Rs. 100', DateTime(2026)),], perSender: 0), isEmpty);
  });
}
