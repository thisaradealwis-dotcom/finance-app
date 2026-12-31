import '../due.dart';
import '../entry.dart';

class FinancialInsight {
  const FinancialInsight({
    required this.id,
    required this.title,
    required this.message,
    required this.severity,
    required this.confidence,
    required this.evidence,
  });

  final String id;
  final String title;
  final String message;
  final String severity;
  final double confidence;
  final Map<String, int> evidence;
}

class RecurringExpenseCandidate {
  const RecurringExpenseCandidate({
    required this.category,
    required this.occurrences,
    required this.averageAmountCents,
    required this.averageIntervalDays,
  });

  final String category;
  final int occurrences;
  final int averageAmountCents;
  final int averageIntervalDays;
}

class DebtPriorityCandidate {
  const DebtPriorityCandidate({
    required this.accountType,
    required this.outstandingCents,
    required this.interestRateBps,
    required this.monthlyPaymentCents,
    required this.minimumPaymentCents,
  });

  final String accountType;
  final int outstandingCents;
  final int interestRateBps;
  final int? monthlyPaymentCents;
  final int? minimumPaymentCents;
}

class FinancialSnapshot {
  const FinancialSnapshot({
    required this.incomeCents,
    required this.expenseCents,
    required this.netCents,
    required this.savingsRate,
    required this.monthsWithData,
    required this.largestCategory,
    required this.largestCategoryCents,
    required this.categoryExpenseCents,
    required this.currentMonthCategoryExpenseCents,
    required this.previousMonthCategoryExpenseCents,
    required this.upcomingDuesCents,
    required this.overdueDuesCents,
    required this.outstandingDebtCents,
    required this.accountsMissingInterestRate,
    required this.currentMonthIncomeCents,
    required this.currentMonthExpenseCents,
    required this.previousMonthIncomeCents,
    required this.previousMonthExpenseCents,
    required this.threeMonthAverageIncomeCents,
    required this.threeMonthAverageExpenseCents,
    required this.recurringExpenses,
    required this.debtPriorities,
    required this.invalidDateCount,
    required this.insights,
  });

  /// Totals across all valid, non-future, non-deleted records.
  final int incomeCents;
  final int expenseCents;
  final int netCents;
  final double? savingsRate;
  final int monthsWithData;
  final String? largestCategory;
  final int largestCategoryCents;
  final Map<String, int> categoryExpenseCents;
  final Map<String, int> currentMonthCategoryExpenseCents;
  final Map<String, int> previousMonthCategoryExpenseCents;
  final int upcomingDuesCents;
  final int overdueDuesCents;
  final int outstandingDebtCents;
  final int accountsMissingInterestRate;

  /// Calendar-month totals. The current month is naturally a partial period.
  final int currentMonthIncomeCents;
  final int currentMonthExpenseCents;
  final int previousMonthIncomeCents;
  final int previousMonthExpenseCents;

  /// Only populated when each of the three preceding complete months has data.
  final int? threeMonthAverageIncomeCents;
  final int? threeMonthAverageExpenseCents;

  /// Candidates only; users must confirm whether these are subscriptions/bills.
  final List<RecurringExpenseCandidate> recurringExpenses;
  final List<DebtPriorityCandidate> debtPriorities;
  final int invalidDateCount;
  final List<FinancialInsight> insights;
}

class FinancialIntelligenceEngine {
  const FinancialIntelligenceEngine();

  FinancialSnapshot analyse({
    required List<Entry> entries,
    required List<Due> dues,
    required List<Map<String, Object?>> accounts,
    required DateTime asOf,
  }) {
    final today = DateTime(asOf.year, asOf.month, asOf.day);
    final currentMonth = _monthKey(today);
    final previousMonth = _monthKey(DateTime(today.year, today.month - 1));
    final monthly = <String, _MonthTotals>{};
    final categories = <String, int>{};
    final currentMonthCategories = <String, int>{};
    final previousMonthCategories = <String, int>{};
    final validEntries = <Entry>[];
    var invalidDates = 0;
    var income = 0;
    var expenses = 0;

    for (final entry in entries) {
      if (entry.deleted) continue;
      if (!isValidEntryDate(entry.date)) {
        invalidDates++;
        continue;
      }
      final date = DateTime(
        int.parse(entry.date.substring(0, 4)),
        int.parse(entry.date.substring(5, 7)),
        int.parse(entry.date.substring(8, 10)),
      );
      if (date.isAfter(today) || entry.amountCents <= 0) continue;
      validEntries.add(entry);
      final month = _monthKey(date);
      final totals = monthly.putIfAbsent(month, _MonthTotals.new);
      if (entry.isIncome) {
        income += entry.amountCents;
        totals.income += entry.amountCents;
      } else {
        expenses += entry.amountCents;
        totals.expenses += entry.amountCents;
        final category = entry.category.trim().isEmpty ? 'Uncategorised' : entry.category.trim();
        categories[category] = (categories[category] ?? 0) + entry.amountCents;
        if (month == currentMonth) {
          currentMonthCategories[category] =
              (currentMonthCategories[category] ?? 0) + entry.amountCents;
        } else if (month == previousMonth) {
          previousMonthCategories[category] =
              (previousMonthCategories[category] ?? 0) + entry.amountCents;
        }
      }
    }

    final rankedCategories = categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final net = income - expenses;
    final current = monthly[currentMonth] ?? _MonthTotals();
    final previous = monthly[previousMonth] ?? _MonthTotals();

    final recurring = _findRecurringExpenses(validEntries);
    final completedMonthKeys = List.generate(
      3,
      (index) => _monthKey(DateTime(today.year, today.month - (index + 1))),
    );
    final completeMonthsHaveData =
        completedMonthKeys.every((month) => monthly.containsKey(month));
    int? projectedIncome;
    int? projectedExpenses;
    if (completeMonthsHaveData) {
      projectedIncome = completedMonthKeys.fold<int>(
            0,
            (sum, month) => sum + monthly[month]!.income,
          ) ~/
          3;
      projectedExpenses = completedMonthKeys.fold<int>(
            0,
            (sum, month) => sum + monthly[month]!.expenses,
          ) ~/
          3;
    }

    final unpaid = dues.where((due) => !due.deleted && !due.paid);
    final upcoming = unpaid
        .where((due) => due.daysLeft(today) >= 0 && due.daysLeft(today) <= 30)
        .fold<int>(0, (sum, due) => sum + due.amountCents);
    final overdue = unpaid
        .where((due) => due.daysLeft(today) < 0)
        .fold<int>(0, (sum, due) => sum + due.amountCents);

    final activeAccounts = accounts
        .where((account) => account['active'] is num && (account['active'] as num) == 1)
        .toList();
    final debt = activeAccounts.fold<int>(
      0,
      (sum, account) => sum + _asInt(account['outstanding_cents']),
    );
    final debtAccounts = activeAccounts.where(
      (account) => _asInt(account['outstanding_cents']) > 0,
    ).toList();
    final missingRates = debtAccounts.where((account) {
      final outstanding = _asInt(account['outstanding_cents']);
      return outstanding > 0 && account['interest_rate_bps'] == null;
    }).length;

    final debtPriorities = missingRates == 0
        ? debtAccounts.map((account) => DebtPriorityCandidate(
              accountType: account['account_type'] as String? ?? 'Debt account',
              outstandingCents: _asInt(account['outstanding_cents']),
              interestRateBps: _asInt(account['interest_rate_bps']),
              monthlyPaymentCents: account['monthly_payment_cents'] is num
                  ? _asInt(account['monthly_payment_cents'])
                  : null,
              minimumPaymentCents: account['minimum_payment_cents'] is num
                  ? _asInt(account['minimum_payment_cents'])
                  : null,
            )).toList()
        : <DebtPriorityCandidate>[];
    debtPriorities.sort(
      (a, b) => b.interestRateBps.compareTo(a.interestRateBps),
    );

    final insights = <FinancialInsight>[];
    if (validEntries.isEmpty) {
      insights.add(const FinancialInsight(
        id: 'no-ledger-data',
        title: 'Start with your records',
        message: 'Add or import transactions before drawing conclusions.',
        severity: 'info',
        confidence: 1,
        evidence: {},
      ));
    } else {
      if (net < 0) {
        insights.add(FinancialInsight(
          id: 'negative-cash-flow',
          title: 'Recorded spending exceeds income',
          message: 'Recorded expenses exceed recorded income. Check for missing income or incorrectly classified transactions.',
          severity: 'high',
          confidence: 1,
          evidence: {
            'income_cents': income,
            'expense_cents': expenses,
            'net_cents': net,
          },
        ));
      } else if (income > 0) {
        insights.add(FinancialInsight(
          id: 'positive-cash-flow',
          title: 'Recorded cash flow is positive',
          message: 'Recorded income exceeds expenses. Reserve upcoming commitments before treating the difference as savings.',
          severity: 'info',
          confidence: 1,
          evidence: {
            'income_cents': income,
            'expense_cents': expenses,
            'net_cents': net,
          },
        ));
      }

      if (rankedCategories.isNotEmpty) {
        insights.add(FinancialInsight(
          id: 'largest-expense-category',
          title: 'Largest recorded expense category',
          message: '${rankedCategories.first.key} is the largest category. This does not mean the spending is unnecessary.',
          severity: 'info',
          confidence: 1,
          evidence: {'category_expense_cents': rankedCategories.first.value},
        ));
      }
      if (monthly.length < 3) {
        insights.add(FinancialInsight(
          id: 'limited-history',
          title: 'More history will improve analysis',
          message: 'Fewer than three calendar months contain records. Trend and forecast estimates are not reliable yet.',
          severity: 'warning',
          confidence: 1,
          evidence: {'months_with_data': monthly.length},
        ));
      }
    }

    if (invalidDates > 0) {
      insights.add(FinancialInsight(
        id: 'invalid-transaction-dates',
        title: 'Some records need date review',
        message: 'Some active transactions have invalid dates and were excluded from analysis.',
        severity: 'warning',
        confidence: 1,
        evidence: {'excluded_records': invalidDates},
      ));
    }
    if (recurring.isNotEmpty) {
      insights.add(FinancialInsight(
        id: 'possible-recurring-expenses',
        title: 'Possible recurring expenses found',
        message: 'Some expenses repeat with similar descriptions, amounts and timing. Confirm whether they are subscriptions, bills or regular purchases.',
        severity: 'info',
        confidence: 0.65,
        evidence: {
          'candidate_groups': recurring.length,
          'matched_transactions': recurring.fold<int>(0, (sum, item) => sum + item.occurrences),
        },
      ));
    }
    if (projectedExpenses != null && projectedIncome != null) {
      insights.add(FinancialInsight(
        id: 'monthly-run-rate',
        title: 'Three-month monthly run-rate',
        message: 'This is a simple average of the previous three complete months, not a guaranteed forecast.',
        severity: 'info',
        confidence: 0.55,
        evidence: {
          'average_income_cents': projectedIncome,
          'average_expense_cents': projectedExpenses,
          'average_net_cents': projectedIncome - projectedExpenses,
        },
      ));
    }
    if (overdue > 0) {
      insights.add(FinancialInsight(
        id: 'overdue-commitments',
        title: 'Overdue commitments recorded',
        message: 'Review overdue bills and confirm whether they remain outstanding.',
        severity: 'high',
        confidence: 1,
        evidence: {'overdue_amount_cents': overdue},
      ));
    }
    if (upcoming > 0) {
      insights.add(FinancialInsight(
        id: 'upcoming-commitments',
        title: 'Payments due within 30 days',
        message: 'Plan for these commitments before allocating money elsewhere.',
        severity: 'warning',
        confidence: 1,
        evidence: {'upcoming_due_cents': upcoming},
      ));
    }
    if (debt > 0 && missingRates > 0) {
      insights.add(FinancialInsight(
        id: 'missing-interest-rates',
        title: 'Debt information is incomplete',
        message: 'Add confirmed interest rates before comparing repayment strategies. No rate has been assumed.',
        severity: 'warning',
        confidence: 1,
        evidence: {'accounts_missing_interest_rate': missingRates},
      ));
    }

    return FinancialSnapshot(
      incomeCents: income,
      expenseCents: expenses,
      netCents: net,
      savingsRate: income == 0 ? null : net / income,
      monthsWithData: monthly.length,
      largestCategory: rankedCategories.isEmpty ? null : rankedCategories.first.key,
      largestCategoryCents: rankedCategories.isEmpty ? 0 : rankedCategories.first.value,
      categoryExpenseCents: Map.unmodifiable(categories),
      currentMonthCategoryExpenseCents: Map.unmodifiable(currentMonthCategories),
      previousMonthCategoryExpenseCents: Map.unmodifiable(previousMonthCategories),
      upcomingDuesCents: upcoming,
      overdueDuesCents: overdue,
      outstandingDebtCents: debt,
      accountsMissingInterestRate: missingRates,
      currentMonthIncomeCents: current.income,
      currentMonthExpenseCents: current.expenses,
      previousMonthIncomeCents: previous.income,
      previousMonthExpenseCents: previous.expenses,
      threeMonthAverageIncomeCents: projectedIncome,
      threeMonthAverageExpenseCents: projectedExpenses,
      recurringExpenses: List.unmodifiable(recurring),
      debtPriorities: List.unmodifiable(debtPriorities),
      invalidDateCount: invalidDates,
      insights: List.unmodifiable(insights),
    );
  }

  List<RecurringExpenseCandidate> _findRecurringExpenses(List<Entry> entries) {
    final groups = <String, List<Entry>>{};
    for (final entry in entries) {
      if (entry.isIncome) continue;
      final note = _normaliseDescription(entry.note);
      if (note.length < 3) continue;
      final key = '${entry.category.trim().toLowerCase()}|$note';
      groups.putIfAbsent(key, () => <Entry>[]).add(entry);
    }

    final candidates = <RecurringExpenseCandidate>[];
    for (final group in groups.values) {
      if (group.length < 3) continue;
      group.sort((a, b) => a.date.compareTo(b.date));
      final amounts = group.map((entry) => entry.amountCents).toList();
      final averageAmount = amounts.fold<int>(0, (sum, amount) => sum + amount) ~/ amounts.length;
      if (averageAmount <= 0) continue;
      final amountsAreSimilar = amounts.every(
        (amount) => (amount - averageAmount).abs() <= averageAmount * 0.20,
      );
      if (!amountsAreSimilar) continue;

      final dates = group.map((entry) => DateTime.parse(entry.date)).toList();
      final intervals = <int>[];
      for (var index = 1; index < dates.length; index++) {
        intervals.add(dates[index].difference(dates[index - 1]).inDays);
      }
      final averageInterval = intervals.fold<int>(0, (sum, days) => sum + days) ~/ intervals.length;
      final weekly = intervals.every((days) => days >= 5 && days <= 9);
      final fortnightly = intervals.every((days) => days >= 12 && days <= 16);
      final monthly = intervals.every((days) => days >= 25 && days <= 35);
      final recurringPattern = weekly || fortnightly || monthly;
      if (!recurringPattern) continue;

      candidates.add(RecurringExpenseCandidate(
        category: group.first.category,
        occurrences: group.length,
        averageAmountCents: averageAmount,
        averageIntervalDays: averageInterval,
      ));
    }
    candidates.sort((a, b) => b.occurrences.compareTo(a.occurrences));
    return candidates.take(10).toList();
  }

  String _normaliseDescription(String value) => value
      .toLowerCase()
      .replaceAll(RegExp('[0-9]+'), ' ')
      .replaceAll(RegExp(r'[-.,:/]+'), ' ')
      .trim()
      .split(' ')
      .where((part) => part.isNotEmpty)
      .join(' ');

  int _asInt(Object? value) => value is num ? value.toInt() : 0;

  String _monthKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';
}

class _MonthTotals {
  int income = 0;
  int expenses = 0;
}
