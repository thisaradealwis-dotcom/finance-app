import 'package:finance_app/entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads amounts exactly', () {
    expect(parseCents('1,250.50'), 125050);
    expect(parseCents('0.1'), 10);
    expect(parseCents('300'), 30000);
    expect(parseCents('12.345'), isNull);
    expect(parseCents('-5'), isNull);
    expect(parseCents('abc'), isNull);
  });

  test('writes amounts with separators', () {
    expect(formatCents(125050), '1,250.50');
    expect(formatCents(-100000000), '-1,000,000.00');
    expect(formatCents(5), '0.05');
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
}
