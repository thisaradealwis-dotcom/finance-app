import 'financial_intelligence.dart';
import 'financial_intelligence_v2.dart';
import '../entry.dart';

/// Answers a small, explicit set of finance questions without a language model.
/// All figures come from the already-calculated local snapshot.
class FinancialQuestionService {
  const FinancialQuestionService();

  String answer(String question, FinancialSnapshot snapshot, {FinancialIntelligenceV2Snapshot? advanced}) {
    final query = question.toLowerCase().trim();
    if (query.isEmpty) {
      return 'Enter a question about your recorded income, expenses, bills, debt or recurring payments.';
    }

    if (advanced != null && (query.contains('subscription') || query.contains('recurring'))) {
      if (advanced.recurringPayments.isEmpty) {
        return 'No reliable recurring-payment pattern was detected. This does not prove that no subscriptions exist; descriptions or history may be incomplete.';
      }
      final paymentCandidates = advanced.recurringPayments
          .where((item) => item.kind != RecurringPaymentKind.recurringTransfer)
          .length;
      final transferCandidates = advanced.recurringPayments
          .where((item) => item.kind == RecurringPaymentKind.recurringTransfer)
          .length;
      return 'I found $paymentCandidates recurring payment candidate(s) and $transferCandidates recurring outgoing transfer candidate(s). Within 30 days, estimated payments total LKR ${formatCents(advanced.expectedRecurringPaymentsNext30DaysCents)} and transfers total LKR ${formatCents(advanced.expectedRecurringTransfersNext30DaysCents)}. These are patterns to review, not confirmed subscriptions or standing orders.';
    }
    if (advanced != null && query.contains('transfer')) {
      return 'Your statement history has ${advanced.transfers.confirmedLineCount} confirmed transfer line(s), ${advanced.transfers.pairs.length} paired transfer(s), and ${advanced.transfers.unpairedConfirmedCount} unpaired line(s). ${advanced.transfers.reviewCandidates.length} possible transfer(s) still need review. Unconfirmed lines have not been reclassified.';
    }
    if (advanced != null && (query.contains('unusual') || query.contains('large transaction') || query.contains('abnormal'))) {
      if (advanced.unusualExpenses.isEmpty) {
        return 'No unusual expense amount was detected with the available category sample sizes. This is not fraud monitoring.';
      }
      return 'I found ${advanced.unusualExpenses.length} unusual amount candidate(s). Review them in the Unusual expense amounts section. A high amount is not proof of fraud or unnecessary spending.';
    }
    if (advanced != null && (query.contains('spending trend') || query.contains('spending pace') || query.contains('budget'))) {
      final count = advanced.spendingTrends.where((item) => item.aboveRecentAverage).length;
      return count == 0
          ? 'No category is currently pacing materially above its three-complete-month average, or there is not enough history for a comparison. These are historical guardrails, not a user-defined budget.'
          : '$count category/categories are pacing above their recent average. Review the Spending trends section. Month-end pace is an estimate, not a guaranteed forecast.';
    }
    if (advanced != null && (query.contains('debt') || query.contains('loan') || query.contains('lease') || query.contains('credit card')) && (query.contains('interest') || query.contains('payoff') || query.contains('payment') || query.contains('repay') || query.contains('minimum'))) {
      return 'Your active accounts show LKR ${formatCents(advanced.debt.totalOutstandingCents)} outstanding. Estimated monthly interest from confirmed rates is LKR ${formatCents(advanced.debt.estimatedMonthlyInterestCents)}. ${advanced.debt.accountsMissingInterestRate} balance-bearing account(s) lack a confirmed rate and ${advanced.debt.accountsMissingPaymentAmount} loan/lease account(s) lack a scheduled payment amount. Payoff estimates are shown only when both inputs are available.';
    }

    if (query.contains('overdue')) {
      return 'Your recorded overdue commitments total LKR ${formatCents(snapshot.overdueDuesCents)}. Check each bill to confirm it is still unpaid.';
    }
    if (query.contains('upcoming') || query.contains('due') || query.contains('bill')) {
      return 'Your recorded unpaid commitments due within 30 days total LKR ${formatCents(snapshot.upcomingDuesCents)}.';
    }
    if (query.contains('debt') || query.contains('loan') || query.contains('lease') || query.contains('credit card')) {
      if (snapshot.outstandingDebtCents == 0) {
        return 'No outstanding debt balance is recorded in your active financial accounts.';
      }
      if (snapshot.accountsMissingInterestRate > 0) {
        return 'Your active accounts show LKR ${formatCents(snapshot.outstandingDebtCents)} outstanding. Interest rates are missing for ${snapshot.accountsMissingInterestRate} account(s), so a reliable repayment priority cannot be calculated yet.';
      }
      return 'Your active accounts show LKR ${formatCents(snapshot.outstandingDebtCents)} outstanding. The Advisor can order these balances by their confirmed interest rates, but it cannot calculate a repayment date without a confirmed payment plan.';
    }
    if (query.contains('recurring') || query.contains('subscription')) {
      if (snapshot.recurringExpenses.isEmpty) {
        return 'No likely recurring expense pattern was detected. This does not prove that you have no subscriptions; descriptions and transaction history may be incomplete.';
      }
      return 'I found ${snapshot.recurringExpenses.length} possible recurring expense pattern(s). Review them in the Possible recurring expenses section. They are candidates, not confirmed subscriptions.';
    }
    if (query.contains('largest') || query.contains('category')) {
      final category = snapshot.largestCategory;
      if (category == null) return 'There is not enough recorded expense data to identify a largest category.';
      return 'Your largest recorded expense category is $category, totalling LKR ${formatCents(snapshot.largestCategoryCents)} across the available history.';
    }
    if (query.contains('forecast') || query.contains('next month') || query.contains('average')) {
      final income = snapshot.threeMonthAverageIncomeCents;
      final expenses = snapshot.threeMonthAverageExpenseCents;
      if (income == null || expenses == null) {
        return 'A run-rate estimate is not available yet. The Advisor needs records in each of the previous three complete calendar months.';
      }
      return 'The previous three complete months average LKR ${formatCents(income)} income and LKR ${formatCents(expenses)} expenses per month. This is a simple historical average, not a guaranteed forecast.';
    }
    if (query.contains('last month')) {
      return 'Last month’s recorded totals were LKR ${formatCents(snapshot.previousMonthIncomeCents)} income and LKR ${formatCents(snapshot.previousMonthExpenseCents)} expenses.';
    }
    if (query.contains('this month') || query.contains('current month')) {
      return 'This month’s recorded totals so far are LKR ${formatCents(snapshot.currentMonthIncomeCents)} income and LKR ${formatCents(snapshot.currentMonthExpenseCents)} expenses.';
    }
    if (query.contains('income')) {
      return 'Across all valid recorded transactions, income totals LKR ${formatCents(snapshot.incomeCents)}.';
    }
    if (query.contains('spend') || query.contains('expense')) {
      return 'Across all valid recorded transactions, expenses total LKR ${formatCents(snapshot.expenseCents)}.';
    }
    if (query.contains('saving') ||
        query.contains('cash flow') ||
        query.contains('balance') ||
        query.contains('save')) {
      final ratio = snapshot.savingsRate == null
          ? 'unavailable'
          : '${(snapshot.savingsRate! * 100).toStringAsFixed(1)}%';
      return 'Across all valid recorded transactions, income minus expenses is '
          'LKR ${formatCents(snapshot.netCents)}. The all-record net-to-income '
          'ratio is $ratio. This is not your bank balance or verified available cash.';
    }

    return 'I can answer questions about recorded income, expenses, this month, last month, cash flow, upcoming bills, overdue commitments, debt, recurring expenses and the three-month run-rate. Answers use only records stored on this device.';
  }
}
