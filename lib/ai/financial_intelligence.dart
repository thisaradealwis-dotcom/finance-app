import '../due.dart';
import '../entry.dart';

/// Deterministic, explainable financial analysis. No network or model calls.
class FinancialSnapshot {
  const FinancialSnapshot({
    required this.incomeCents,
    required this.expenseCents,
    required this.netCents,
    required this.savingsRate,
    required this.monthsWithData,
    required this.largestCategory,
    required this.largestCategoryCents,
    required this.upcomingDuesCents,
    required this.overdueDuesCents,
    required this.outstandingDebtCents,
    required this.accountsMissingInterestRate,
    required this.insights,
  });

  final int incomeCents;
  final int expenseCents;
  final int netCents;
  final double? savingsRate;
  final int monthsWithData;
  final String? largestCategory;
  final int largestCategoryCents;
  final int upcomingDuesCents;
  final int overdueDuesCents;
  final int outstandingDebtCents;
  final int accountsMissingInterestRate;
  final List<FinancialInsight> insights;
}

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

/// Analyses only saved, non-deleted records. All amounts are integer cents.
class FinancialIntelligenceEngine {
  const FinancialIntelligenceEngine();

  FinancialSnapshot analyse({
    required List<Entry> entries,
    required List<Due> dues,
    required List<Map<String, Object?>> accounts,
    required DateTime asOf,
  }) {
    final active = entries.where((e) => !e.deleted).toList();
    var income = 0;
    var expenses = 0;
    final categories = <String, int>{};
    final monthKeys = <String>{};
    for (final e in active) {
      monthKeys.add(e.date.substring(0, 7));
      if (e.isIncome) {
        income += e.amountCents;
      } else {
        expenses += e.amountCents;
        categories[e.category] = (categories[e.category] ?? 0) + e.amountCents;
      }
    }
    final sorted = categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final net = income - expenses;
    final unpaid = dues.where((d) => !d.deleted && !d.paid).toList();
    final upcoming = unpaid.where((d) {
      final days = d.daysLeft(asOf);
      return days >= 0 && days <= 30;
    }).fold<int>(0, (sum, d) => sum + d.amountCents);
    final overdue = unpaid.where((d) => d.daysLeft(asOf) < 0)
        .fold<int>(0, (sum, d) => sum + d.amountCents);
    final activeAccounts = accounts.where((a) => a['active'] == 1).toList();
    final debt = activeAccounts.fold<int>(0, (sum, a) =>
      sum + ((a['outstanding_cents'] as num?)?.toInt() ?? 0));
    final missingRate = activeAccounts.where((a) =>
      a['outstanding_cents'] != 0 && a['interest_rate_bps'] == null).length;

    final insights = <FinancialInsight>[];
    if (active.isEmpty) {
      insights.add(const FinancialInsight(
        id: 'no-ledger-data', title: 'Start with your records',
        message: 'Add or import transactions before drawing conclusions about your finances.',
        severity: 'info', confidence: 1, evidence: {},
      ));
    } else {
      if (net < 0) {
        insights.add(FinancialInsight(
          id: 'negative-cash-flow', title: 'Recorded spending exceeds income',
          message: 'Your recorded expenses are higher than recorded income for the available records. Check missing income and large expenses.',
          severity: 'high', confidence: 1,
          evidence: {'income_cents': income, 'expense_cents': expenses, 'net_cents': net},
        ));
      } else if (income > 0) {
        insights.add(FinancialInsight(
          id: 'positive-cash-flow', title: 'Recorded cash flow is positive',
          message: 'Recorded income exceeds expenses. Set aside upcoming commitments before treating the surplus as available savings.',
          severity: 'info', confidence: 1,
          evidence: {'income_cents': income, 'expense_cents': expenses, 'net_cents': net},
        ));
      }
      if (sorted.isNotEmpty) {
        insights.add(FinancialInsight(
          id: 'largest-expense-category', title: 'Largest recorded expense category',
          message: '${sorted.first.key} is the largest category in the records analysed. This is a review prompt, not a judgement that the spending is unnecessary.',
          severity: 'info', confidence: 1,
          evidence: {'category_expense_cents': sorted.first.value},
        ));
      }
      if (monthKeys.length < 3) {
        insights.add(FinancialInsight(
          id: 'limited-history', title: 'More history will improve analysis',
          message: 'Fewer than three months contain transactions. Trends and recurring-payment estimates are not reliable yet.',
          severity: 'warning', confidence: 1,
          evidence: {'months_with_data': monthKeys.length},
        ));
      }
    }
    if (overdue > 0) {
      insights.add(FinancialInsight(
        id: 'overdue-commitments', title: 'Overdue commitments recorded',
        message: 'Review overdue bills and confirm whether they are still outstanding.',
        severity: 'high', confidence: 1,
        evidence: {'overdue_amount_cents': overdue},
      ));
    }
    if (upcoming > 0) {
      insights.add(FinancialInsight(
        id: 'upcoming-commitments', title: 'Payments due within 30 days',
        message: 'Plan for these recorded commitments before allocating money elsewhere.',
        severity: 'warning', confidence: 1,
        evidence: {'upcoming_due_cents': upcoming},
      ));
    }
    if (debt > 0 && missingRate > 0) {
      insights.add(FinancialInsight(
        id: 'missing-interest-rates', title: 'Debt information is incomplete',
        message: 'Add confirmed interest rates before comparing repayment strategies. No rate has been assumed.',
        severity: 'warning', confidence: 1,
        evidence: {'accounts_missing_interest_rate': missingRate},
      ));
    }
    return FinancialSnapshot(
      incomeCents: income, expenseCents: expenses, netCents: net,
      savingsRate: income == 0 ? null : net / income,
      monthsWithData: monthKeys.length,
      largestCategory: sorted.isEmpty ? null : sorted.first.key,
      largestCategoryCents: sorted.isEmpty ? 0 : sorted.first.value,
      upcomingDuesCents: upcoming, overdueDuesCents: overdue,
      outstandingDebtCents: debt, accountsMissingInterestRate: missingRate,
      insights: List.unmodifiable(insights),
    );
  }
}
