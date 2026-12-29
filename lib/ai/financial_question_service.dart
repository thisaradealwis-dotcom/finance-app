import 'financial_intelligence.dart';
import '../entry.dart';

/// Answers a small, explicit set of finance questions without a language model.
/// All figures come from the already-calculated local snapshot.
class FinancialQuestionService {
  const FinancialQuestionService();

  String answer(String question, FinancialSnapshot snapshot) {
    final query = question.toLowerCase().trim();
    if (query.isEmpty) {
      return 'Enter a question about your recorded income, expenses, bills, debt or recurring payments.';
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
