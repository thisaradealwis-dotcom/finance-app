import 'package:finance_app/records/models/entry.dart';
import 'package:finance_app/advisor/goals/goals.dart';
import 'package:flutter_test/flutter_test.dart';

Entry spend(String date, int cents, {bool income = false}) => Entry(
    id: '$date-$cents-$income',
    isIncome: income,
    amountCents: cents,
    category: 'Food',
    date: date,
    updatedAt: 1);

void main() {
  test('averages only full months of spending', () {
    final now = DateTime(2026, 12, 15);
    expect(averageMonthlySpending([spend('2026-12-01', 900)], now), isNull);
    expect(
        averageMonthlySpending([
          spend('2026-10-05', 1000),
          spend('2026-11-05', 3000),
          spend('2026-11-06', 9999, income: true),
          spend('2026-12-01', 900),
          spend('2025-11-01', 500000),
        ], now),
        2000);
  });

  test('targets and progress', () {
    expect(emergencyTarget(1000, 6), 6000);
    expect(independenceTarget(1000, 25), 300000);
    expect(progress(3000, 6000), 0.5);
    expect(progress(9000, 6000), 1);
    expect(progress(5, 0), 0);
  });
}
