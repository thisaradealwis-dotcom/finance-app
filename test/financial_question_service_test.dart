import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/ai/financial_intelligence.dart';
import 'package:finance_app/ai/financial_question_service.dart';
import 'package:finance_app/entry.dart';

void main() {
  const engine = FinancialIntelligenceEngine();
  const questions = FinancialQuestionService();

  test('offline question answers use the current month aggregates', () {
    final snapshot = engine.analyse(
      entries: [
        Entry(
          id: 'income',
          isIncome: true,
          amountCents: 200000,
          category: 'Salary',
          date: '2026-12-01',
          updatedAt: 1,
        ),
        Entry(
          id: 'expense',
          isIncome: false,
          amountCents: 75000,
          category: 'Food',
          date: '2026-12-02',
          updatedAt: 1,
        ),
      ],
      dues: [],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );

    final answer = questions.answer('How much did I spend this month?', snapshot);
    expect(answer, contains('LKR 750.00'));
    expect(answer, contains('LKR 2,000.00'));
  });

  test('offline debt answer discloses missing rate data', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [
        {'active': 1, 'outstanding_cents': 500000, 'interest_rate_bps': null},
      ],
      asOf: DateTime(2026, 12, 29),
    );

    final answer = questions.answer('How much debt do I have?', snapshot);
    expect(answer, contains('LKR 5,000.00'));
    expect(answer, contains('Interest rates are missing'));
  });

  test('unknown questions return supported topics without inventing answers', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );

    final answer = questions.answer('Will I become rich next year?', snapshot);
    expect(answer, contains('I can answer questions about'));
    expect(answer, isNot(contains('You will')));
  });
}
