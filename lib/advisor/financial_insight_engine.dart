import '../due.dart';
import '../entry.dart';

enum InsightSeverity { info, caution, urgent }

class FinancialInsight {
  const FinancialInsight({
    required this.id,
    required this.title,
    required this.message,
    required this.severity,
    required this.evidence,
    required this.confidence,
  });

  final String id;
  final String title;
  final String message;
  final InsightSeverity severity;
  final Map<String, int> evidence;
  /// Confidence in the pattern, not a guarantee that the advice is suitable.
  final double confidence;
}

class FinancialSnapshot {
  const FinancialSnapshot({
    required this.incomeCents,
    required this.expenseCents,
    required this.netCashFlowCents,
    required this.savingsRatePercent,
    required this.unpaidDueCents,
    required this.upcomingDueCents,
    required this.outstandingDebtCents,
    required this.monthsOfData,
    required this.activeTransactionCount,
  });

  final int incomeCents;
  final int expenseCents;
  final int netCashFlowCents;
  final double? savingsRatePercent;
  final int unpaidDueCents;
  final int upcomingDueCents;
  final int outstandingDebtCents;
  final int monthsOfData;
  final int activeTransactionCount;
}

class FinancialAdviceResult {
  const FinancialAdviceResult({
    required this.snapshot,
    required this.insights,
    required this.dataLimitations,
    required this.generatedAt,
  });

  final FinancialSnapshot snapshot;
  final List<FinancialInsight> insights;
  final List<String> dataLimitations;
  final DateTime generatedAt;
}

/// Deterministic, offline-first financial analysis.
///
/// This is the safe foundation for the future on-device AI advisor. It does
/// not call a network service, infer a verified bank balance, or execute
/// payments. Every insight carries numeric evidence and a confidence score.
class FinancialInsightEngine {
  const FinancialInsightEngine();

  FinancialAdviceResult analyse({
    required List<Entry> entries,
    required List<Due> dues,
    required List<Map<String, Object?>> accounts,
    DateTime? asOf,
  }) {
    final today = asOf ?? DateTime.now();
    final active = entries.where((e) => !e.deleted).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    var income = 0;
    var expenses = 0;
    final monthKeys = <String>{};
    final monthly = <String, ({int income, int expenses})>{};
    final categoryByMonth = <String, Map<String, int>>{};

    for (final entry in active) {
      if (!isValidEntryDate(entry.date)) continue;
      final key = entry.date.substring(0, 7);
      monthKeys.add(key);
      final current = monthly[key] ?? (income: 0, expenses: 0);
      if (entry.isIncome) {
        income += entry.amountCents;
        monthly[key] = (income: current.income + entry.amountCents,
            expenses: current.expenses);
      } else {
        expenses += entry.amountCents;
        monthly[key] = (income: current.income,
            expenses: current.expenses + entry.amountCents);
        final byCategory = categoryByMonth.putIfAbsent(key, () => {});
        byCategory[entry.category] =
            (byCategory[entry.category] ?? 0) + entry.amountCents;
      }
    }

    final net = income - expenses;
    final unpaid = dues.where((d) => !d.paid && !d.deleted).toList();
    final unpaidTotal = unpaid.fold<int>(0, (sum, d) => sum + d.amountCents);
    final upcoming = unpaid.where((d) {
      final days = d.daysLeft(today);
      return days >= 0 && days <= 30;
    }).fold<int>(0, (sum, d) => sum + d.amountCents);
    final outstandingDebt = accounts
        .where((a) => a['active'] == 1)
        .fold<int>(0, (sum, a) =>
            sum + ((a['outstanding_cents'] as num?)?.toInt() ?? 0));

    final insights = <FinancialInsight>[];
    if (active.isEmpty) {
      insights.add(const FinancialInsight(
        id: 'no_transaction_data',
        title: 'Start with reliable records',
        message: 'Add or import confirmed income and expenses before relying on financial analysis.',
        severity: InsightSeverity.info,
        evidence: {},
        confidence: 1,
      ));
    } else if (income == 0) {
      insights.add(FinancialInsight(
        id: 'income_missing',
        title: 'Income data is missing',
        message: 'Expenses are recorded, but no income is recorded. The savings rate and affordability cannot be assessed yet.',
        severity: InsightSeverity.caution,
        evidence: {'expense_cents': expenses, 'transaction_count': active.length},
        confidence: 1,
      ));
    } else if (net < 0) {
      insights.add(FinancialInsight(
        id: 'negative_cash_flow',
        title: 'Recorded spending exceeds income',
        message: 'Your recorded expenses are higher than recorded income. Review essential spending and upcoming commitments before setting a savings target.',
        severity: InsightSeverity.urgent,
        evidence: {'income_cents': income, 'expense_cents': expenses, 'net_cents': net},
        confidence: 1,
      ));
    } else {
      insights.add(FinancialInsight(
        id: 'positive_cash_flow',
        title: 'Recorded cash flow is positive',
        message: 'Recorded income exceeds recorded expenses. Check upcoming bills and debt payments before treating the full surplus as available savings.',
        severity: InsightSeverity.info,
        evidence: {'income_cents': income, 'expense_cents': expenses, 'net_cents': net},
        confidence: 1,
      ));
    }

    final currentMonth = '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}';
    final previousMonthDate = DateTime(today.year, today.month - 1);
    final previousMonth = '${previousMonthDate.year.toString().padLeft(4, '0')}-${previousMonthDate.month.toString().padLeft(2, '0')}';
    final currentSpend = monthly[currentMonth]?.expenses ?? 0;
    final previousSpend = monthly[previousMonth]?.expenses ?? 0;
    if (previousSpend > 0 && currentSpend > previousSpend) {
      final increase = currentSpend - previousSpend;
      insights.add(FinancialInsight(
        id: 'monthly_spending_increase',
        title: 'Spending is higher than last month',
        message: 'Recorded spending this month is higher than the previous month. Check whether this is due to timing, one-off purchases or a lasting change.',
        severity: InsightSeverity.caution,
        evidence: {'current_month_expense_cents': currentSpend,
          'previous_month_expense_cents': previousSpend,
          'increase_cents': increase},
        confidence: 0.95,
      ));
    }

    if (upcoming > 0) {
      insights.add(FinancialInsight(
        id: 'upcoming_commitments',
        title: 'Payments due within 30 days',
        message: 'Keep the listed upcoming commitments in your cash-flow plan. Confirm each due amount and date before paying.',
        severity: InsightSeverity.caution,
        evidence: {'upcoming_due_cents': upcoming, 'unpaid_due_cents': unpaidTotal},
        confidence: 1,
      ));
    }

    final latestCategories = categoryByMonth[currentMonth] ?? {};
    final largest = latestCategories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (largest.isNotEmpty) {
      final top = largest.first;
      insights.add(FinancialInsight(
        id: 'largest_spending_category',
        title: 'Largest recorded spending category',
        message: '${top.key} is your largest recorded expense category this month. Review the underlying transactions to decide whether any spending can be reduced.',
        severity: InsightSeverity.info,
        evidence: {'category_expense_cents': top.value, 'month_expense_cents': currentSpend},
        confidence: 1,
      ));
    }

    final limitations = <String>[];
    if (monthKeys.length < 3) {
      limitations.add('Less than three months of records: trend and recurring-payment analysis is limited.');
    }
    if (accounts.isEmpty) {
      limitations.add('No loans, leases or credit cards are recorded; debt affordability is unknown.');
    } else if (accounts.any((a) => a['interest_rate_bps'] == null)) {
      limitations.add('Some debt interest rates are missing; repayment-cost comparisons may be incomplete.');
    }
    if (unpaid.isEmpty) {
      limitations.add('No unpaid bills are recorded; this does not prove that no bills are outstanding.');
    }
    limitations.add('Analysis uses only records saved in this app. It is not a verified bank balance or a substitute for professional financial advice.');

    final snapshot = FinancialSnapshot(
      incomeCents: income,
      expenseCents: expenses,
      netCashFlowCents: net,
      savingsRatePercent: income == 0 ? null : (net / income) * 100,
      unpaidDueCents: unpaidTotal,
      upcomingDueCents: upcoming,
      outstandingDebtCents: outstandingDebt,
      monthsOfData: monthKeys.length,
      activeTransactionCount: active.length,
    );

    return FinancialAdviceResult(
      snapshot: snapshot,
      insights: List.unmodifiable(insights),
      dataLimitations: List.unmodifiable(limitations),
      generatedAt: today,
    );
  }
}
