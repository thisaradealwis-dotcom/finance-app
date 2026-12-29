import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/ai/financial_intelligence.dart';
import 'package:finance_app/ai/financial_intelligence_v2.dart';
import 'package:finance_app/ai/financial_question_service.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/matching.dart';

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

  test('offline Q&A covers recurring payments, transfers and unusual expenses', () {
    final base = engine.analyse(
      entries: [], dues: [], accounts: [], asOf: DateTime(2026, 3, 10),
    );
    final advanced = const FinancialIntelligenceV2Engine().analyse(
      entries: [
        Entry(id: 'r1', isIncome: false, amountCents: 10000, category: 'Entertainment',
            date: '2026-01-05', note: 'Streaming subscription 1', updatedAt: 1),
        Entry(id: 'r2', isIncome: false, amountCents: 10000, category: 'Entertainment',
            date: '2026-02-05', note: 'Streaming subscription 2', updatedAt: 1),
        Entry(id: 'r3', isIncome: false, amountCents: 10000, category: 'Entertainment',
            date: '2026-03-05', note: 'Streaming subscription 3', updatedAt: 1),
      ],
      links: const [],
      accounts: const [],
      asOf: DateTime(2026, 3, 10),
    );
    expect(questions.answer('What subscriptions are recurring?', base, advanced: advanced),
        contains('candidate(s)'));
    expect(questions.answer('Show my transfers', base, advanced: advanced),
        contains('confirmed transfer line(s)'));
    expect(questions.answer('Any unusual spending?', base, advanced: advanced),
        contains('No unusual expense amount'));
  });
  test('offline Q&A distinguishes recurring outgoing transfers', () {
    final base = engine.analyse(
      entries: [], dues: [], accounts: [], asOf: DateTime(2026, 3, 10),
    );
    final advanced = const FinancialIntelligenceV2Engine().analyse(
      entries: const [],
      links: [
        Link(id: 't1', account: 'Current account', date: '2026-01-05',
            cents: 50000, moneyIn: false, status: 'transfer',
            description: 'Standing order to savings', ref: '', entryId: '', updatedAt: 1),
        Link(id: 't2', account: 'Current account', date: '2026-02-05',
            cents: 50000, moneyIn: false, status: 'transfer',
            description: 'Standing order to savings', ref: '', entryId: '', updatedAt: 1),
        Link(id: 't3', account: 'Current account', date: '2026-03-05',
            cents: 50000, moneyIn: false, status: 'transfer',
            description: 'Standing order to savings', ref: '', entryId: '', updatedAt: 1),
      ],
      accounts: const [],
      asOf: DateTime(2026, 3, 10),
    );
    final answer = questions.answer('What recurring transfers do I have?', base, advanced: advanced);
    expect(answer, contains('1 recurring outgoing transfer candidate(s)'));
    expect(answer, contains('LKR 500.00'));
  });

}
