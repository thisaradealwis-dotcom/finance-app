import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/ai/financial_intelligence.dart';
import 'package:finance_app/ai/financial_intelligence_v2.dart';
import 'package:finance_app/ai/financial_question_service.dart';
import 'package:finance_app/entry.dart';
import 'package:finance_app/matching.dart';

void main() {
  const engine = FinancialIntelligenceEngine();
  const advancedEngine = FinancialIntelligenceV2Engine();
  const questions = FinancialQuestionService();

  FinancialSnapshot basicSnapshot() => engine.analyse(
        entries: [
          Entry(id: 'income', isIncome: true, amountCents: 200000,
              category: 'Salary', date: '2026-12-01', updatedAt: 1),
          Entry(id: 'food1', isIncome: false, amountCents: 75000,
              category: 'Food', date: '2026-12-02', updatedAt: 1),
          Entry(id: 'travel1', isIncome: false, amountCents: 25000,
              category: 'Travel', date: '2026-12-03', updatedAt: 1),
        ],
        dues: [],
        accounts: [],
        asOf: DateTime(2026, 12, 29),
      );

  test('understands natural-language current-month spending questions', () {
    final snapshot = basicSnapshot();
    final answer = questions.answer('How much money have I spent so far this month?', snapshot);
    expect(answer, contains('LKR 1,000.00'));
    expect(answer, contains('LKR 2,000.00'));
  });

  test('answers combined income and expense questions without dropping either side', () {
    final answer = questions.answer('Compare my income and expenses', basicSnapshot());
    expect(answer, contains('income totals LKR 2,000.00'));
    expect(answer, contains('expenses total LKR 1,000.00'));
    expect(answer, contains('difference is LKR 1,000.00'));
  });

  test('asks for clarification when multiple spending categories are named', () {
    final answer = questions.answer('How much did I spend on Food and Travel?', basicSnapshot());
    expect(answer, contains('more than one spending category'));
    expect(answer, isNot(contains('LKR 750.00')));
  });
  test('answers the model-routed plural expenses intent', () {
    final answer = questions.answer('expenses', basicSnapshot());
    expect(answer, contains('expenses total LKR 1,000.00'));
  });

  test('answers income-only and expense-only month questions precisely', () {
    final snapshot = basicSnapshot();
    final income = questions.answer('How much did I earn this month?', snapshot);
    final expenses = questions.answer('What were my expenses last month?', snapshot);
    expect(income, contains('income totals LKR 2,000.00'));
    expect(income, isNot(contains('expenses total')));
    expect(expenses, contains('expenses totalled LKR 0.00'));
    expect(expenses, isNot(contains('income')));
  });
  test('answers category-specific spending questions', () {
    final answer = questions.answer('How much did I spend on Food?', basicSnapshot());
    expect(answer, contains('Food'));
    expect(answer, contains('LKR 750.00'));
  });

  test('does not confuse transfers between accounts with date ranges', () {
    final answer = questions.answer(
      'How much did I transfer from my savings account to my current account?',
      basicSnapshot(),
    );
    expect(answer, isNot(contains('date-range totals are not supported')));
    expect(answer, contains('Transfer analysis is not available'));
  });

  test('does not answer unsupported weekly or yearly questions with all-time totals', () {
    final weekly = questions.answer('How much did I spend on Food last week?', basicSnapshot());
    final yearly = questions.answer('What were my expenses this year?', basicSnapshot());
    expect(weekly, contains('Weekly'));
    expect(yearly, contains('date-range totals are not supported'));
    expect(weekly, isNot(contains('LKR 750.00')));
  });

  test('answers category spending for the requested month', () {
    final snapshot = engine.analyse(
      entries: [
        Entry(id: 'food-nov', isIncome: false, amountCents: 50000,
            category: 'Food', date: '2026-11-10', updatedAt: 1),
        Entry(id: 'food-dec', isIncome: false, amountCents: 75000,
            category: 'Food', date: '2026-12-10', updatedAt: 1),
      ],
      dues: [],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );

    final previous = questions.answer('How much did I spend on Food last month?', snapshot);
    final current = questions.answer('How much did I spend on Food this month?', snapshot);
    expect(previous, contains('LKR 500.00'));
    expect(current, contains('LKR 750.00'));
    expect(previous, isNot(contains('LKR 750.00')));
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
    final answer = questions.answer('How much do I owe on my loans?', snapshot);
    expect(answer, contains('LKR 5,000.00'));
    expect(answer, contains('Interest rates are missing'));
  });

  test('unknown questions return supported topics without inventing answers', () {
    final answer = questions.answer('Will I become rich next year?', basicSnapshot());
    expect(answer, contains('I could not confidently match'));
    expect(answer, isNot(contains('You will')));
  });

  test('understands transfer questions from confirmed statement links', () {
    final basic = basicSnapshot();
    final advanced = advancedEngine.analyse(
      entries: [],
      links: [
        Link(id: 'out', account: 'A', description: 'Own account transfer',
            cents: 10000, moneyIn: false, date: '2026-12-01',
            status: 'transfer', entryId: '', ref: '', updatedAt: 1),
        Link(id: 'in', account: 'B', description: 'Own account transfer',
            cents: 10000, moneyIn: true, date: '2026-12-02',
            status: 'transfer', entryId: '', ref: '', updatedAt: 1),
      ],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );
    final answer = questions.answer('How much money did I transfer between accounts?', basic, advanced: advanced);
    expect(answer, contains('1 pair(s)'));
    expect(answer, contains('LKR 100.00 outgoing'));
  });

  test('recognises more natural wording for bills, spending and cash flow', () {
    final snapshot = basicSnapshot();
    expect(questions.answer('What bills are coming up?', snapshot), contains('commitments due within 30 days'));
    expect(questions.answer('Where did my money go?', snapshot), contains('largest recorded expense category'));
    expect(questions.answer('How much money remains?', snapshot), contains('income minus expenses'));
    expect(questions.answer('What changed in spending?', snapshot, advanced: advancedEngine.analyse(entries: [], links: [], accounts: [], asOf: DateTime(2026, 12, 29))), contains('category history'));
  });
  test('understands additional everyday payment and subscription wording', () {
    final snapshot = engine.analyse(
      entries: [],
      dues: [],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );
    expect(
      questions.answer('What should I pay in the next few weeks?', snapshot),
      contains('commitments due within 30 days'),
    );
    expect(
      questions.answer('Do I have autopay or monthly subscriptions?', snapshot),
      contains('recurring'),
    );
  });

  test('matches Sinhala spending category labels locally', () {
    final snapshot = engine.analyse(
      entries: [
        Entry(
          id: 'sinhala-food',
          isIncome: false,
          amountCents: 125000,
          category: 'ආහාර',
          date: '2026-12-02',
          updatedAt: 1,
        ),
      ],
      dues: [],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );
    final answer = questions.answer('How much have I spent on ආහාර?', snapshot);
    expect(answer, contains('ආහාර'));
    expect(answer, contains('LKR 1,250.00'));
  });

  test('understands a plain-language largest-expense question', () {
    final answer = questions.answer(
      'What is my biggest expense category?',
      basicSnapshot(),
    );
    expect(answer, contains('largest recorded expense category'));
  });


  test('recognises common Sinhala and Tamil finance questions', () {
    final snapshot = engine.analyse(
      entries: [
        Entry(
          id: 'sinhala-income',
          isIncome: true,
          amountCents: 300000,
          category: 'Salary',
          date: '2026-12-01',
          updatedAt: 1,
        ),
        Entry(
          id: 'tamil-expense',
          isIncome: false,
          amountCents: 45000,
          category: 'Food',
          date: '2026-12-02',
          updatedAt: 1,
        ),
      ],
      dues: [],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );
    expect(questions.answer('මෙම මාසයේ වියදම්', snapshot), contains('This month'));
    expect(questions.answer('இந்த மாதம் செலவு', snapshot), contains('This month'));
    expect(questions.answer('ආදායම', snapshot), contains('LKR 3,000.00'));
    expect(questions.answer('வருமானம்', snapshot), contains('LKR 3,000.00'));
  });


  test('resolves a short month follow-up using the previous question topic', () {
    final snapshot = engine.analyse(
      entries: [
        Entry(id: 'food-nov', isIncome: false, amountCents: 50000,
            category: 'Food', date: '2026-11-10', updatedAt: 1),
        Entry(id: 'food-dec', isIncome: false, amountCents: 75000,
            category: 'Food', date: '2026-12-10', updatedAt: 1),
      ],
      dues: [],
      accounts: [],
      asOf: DateTime(2026, 12, 29),
    );

    final answer = questions.answer(
      'What about last month?',
      snapshot,
      previousQuestion: 'How much did I spend on Food this month?',
    );
    expect(answer, contains('Last month'));
    expect(answer, contains('Food'));
    expect(answer, contains('LKR 500.00'));
    expect(answer, isNot(contains('LKR 750.00')));
  });

  test('does not invent a follow-up topic when no previous question exists', () {
    final answer = questions.answer('What about last month?', basicSnapshot());
    expect(answer, contains('Last month'));
    expect(answer, contains('recorded totals'));
  });

  test('does not substitute all-time totals for daily or specific-date questions', () {
    final today = questions.answer('How much did I spend today?', basicSnapshot());
    final yesterday = questions.answer('What were my expenses yesterday?', basicSnapshot());
    final date = questions.answer('How much did I spend on 2026-12-02?', basicSnapshot());
    expect(today, contains('Daily'));
    expect(yesterday, contains('Daily'));
    expect(date, contains('custom date-range totals are not supported'));
    expect(today, isNot(contains('all valid recorded transactions')));
  });
  test('does not substitute all-time totals for unsupported custom periods', () {
    final answer = questions.answer(
      'How much did I spend in the last 7 days?',
      basicSnapshot(),
    );
    expect(answer, contains('custom date-range totals are not supported'));
    expect(answer, isNot(contains('all valid recorded transactions')));
  });

}
