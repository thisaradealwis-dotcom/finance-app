import 'financial_intelligence.dart';
import 'financial_intelligence_v2.dart';

/// Formats an integer cent amount with thousands separators and two decimals.
String _formatCents(int cents) {
  final absolute = cents.abs();
  final wholeDigits = (absolute ~/ 100).toString();
  final grouped = StringBuffer();
  for (var index = 0; index < wholeDigits.length; index++) {
    if (index > 0 && (wholeDigits.length - index) % 3 == 0) {
      grouped.write(',');
    }
    grouped.write(wholeDigits[index]);
  }
  final fraction = (absolute % 100).toString().padLeft(2, '0');
  final sign = cents < 0 ? '-' : '';
  return '$sign$grouped.$fraction';
}

/// Local, deterministic question understanding for the Financial Advisor.
///
/// This layer recognises common ways people describe the same financial intent.
/// It never sends a question or financial record to a remote service.
class FinancialQuestionService {
  const FinancialQuestionService();

  String answer(
    String question,
    FinancialSnapshot snapshot, {
    FinancialIntelligenceV2Snapshot? advanced,
    String? previousQuestion,
  }) {
    final resolvedQuestion = _resolveFollowUp(question, previousQuestion);
    final query = _normalise(resolvedQuestion);
    if (query.isEmpty) {
      return 'Ask about your income, spending, bills, debt, transfers, recurring payments or trends.';
    }

    final asksIncome = _matches(query, [
      r'\bincome\b', r'\bearn(?:ed|ing|ings)?\b', r'\bsalary\b',
      r'\bmoney received\b', r'\bpay(?:check|cheque)?\b', r'ආදායම', r'வருமானம்',
    ]);
    final asksExpenses = _matches(query, [
      r'\bspend(?:ing)?\b', r'\bexpenses?\b', r'\bpaid\b',
      r'\bpurchase(?:s)?\b', r'\bmoney out\b', r'වියදම්', r'செலவு',
    ]);

    if (_matches(query, [
      r'\btoday\b', r'\byesterday\b', r'\bdaily\b', r'\bper day\b',
      r'\bthis week\b', r'\blast week\b', r'\bweekly\b',
      r'\bon \d{4}-\d{2}-\d{2}\b', r'\bon \d{4} \d{2} \d{2}\b', r'\bin 20\d{2}\b',
      r'අද', r'ඊයේ', r'දිනපතා', r'இன்று', r'நேற்று', r'தினசரி',
      r'\bthis year\b', r'\blast year\b', r'\byear to date\b',
      r'\bthis quarter\b', r'\blast quarter\b',
      r'\b(?:last|past|previous) \d+ (?:days?|weeks?|months?|years?)\b',
      r'\bwithin the last \d+ days?\b',
      r'\bfrom \d{4}-\d{2}-\d{2} to \d{4}-\d{2}-\d{2}\b',
      r'\bbetween \d{4}-\d{2}-\d{2} and \d{4}-\d{2}-\d{2}\b',
      r'\bfrom \d{1,2}[/-]\d{1,2}(?:[/-]\d{2,4})? to \d{1,2}[/-]\d{1,2}',
      r'\bbetween \d{1,2}[/-]\d{1,2}(?:[/-]\d{2,4})? and \d{1,2}[/-]\d{1,2}',
      r'\bfrom (?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b.+\bto (?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b',
      r'මේ සතියේ', r'ගිය සතියේ', r'පසුගිය සතියේ',
      r'මේ අවුරුද්දේ', r'පසුගිය අවුරුද්දේ',
      r'இந்த வாரம்', r'கடந்த வாரம்', r'இந்த ஆண்டு', r'கடந்த ஆண்டு',
    ])) {
      return 'Daily, weekly, quarterly, yearly and custom date-range totals are not supported yet. I can answer all-time, current-month and previous-month questions; I will not substitute an all-time figure for a narrower period.';
    }

    if (_matches(query, [
      r'\boverdue\b', r'\bpast due\b', r'\blate bill\b',
      r'\bmissed payment\b', r'\bpayment overdue\b', r'\bnot paid\b', r'\bpayment pending\b', r'හිඟ', r'ප්‍රමාද', r'தாமதம்',
    ])) {
      return 'Your recorded overdue commitments total LKR ${_formatCents(snapshot.overdueDuesCents)}. Check each bill to confirm it is still unpaid.';
    }

    if (_matches(query, [
      r'\bupcoming bills?\b', r'\bbills? (?:are )?coming up\b', r'\bnext bills?\b', r'\bwhat bills? (?:are )?due\b',
      r'\bwhen (?:is|are) .* due\b', r'\bpayments? due\b',
      r'\bnext 30 days\b', r'\bupcoming payments?\b', r'\bdue soon\b', r'\bwhat should i pay\b', r'ගෙවිය යුතු', r'ඉදිරි ගෙවීම්', r'செலுத்த வேண்டிய',
    ])) {
      return 'Your recorded unpaid commitments due within 30 days total LKR ${_formatCents(snapshot.upcomingDuesCents)}.';
    }

    if (_matches(query, [
      r'\btransfer', r'\bmoved money\b', r'\bown accounts?\b', r'ගිණුම් අතර මාරු', r'பரிமாற்றம்',
      r'\bbetween accounts\b', r'\baccount to account\b',
    ])) {
      if (advanced == null) {
        return 'Transfer analysis is not available in this view yet. Refresh the Advisor and try again.';
      }
      final transfers = advanced.transfers;
      if (transfers.confirmedLineCount == 0 && transfers.reviewCandidates.isEmpty) {
        return 'No statement lines have been confirmed as transfers, and no likely transfer descriptions are waiting for review.';
      }
      return 'I found ${transfers.confirmedLineCount} statement line(s) marked as transfers: LKR ${_formatCents(transfers.outflowCents)} outgoing and LKR ${_formatCents(transfers.inflowCents)} incoming. ${transfers.pairs.length} pair(s) match across accounts; ${transfers.unpairedConfirmedCount} confirmed line(s) remain unpaired and ${transfers.reviewCandidates.length} possible transfer(s) need review. Only confirmed transfer labels are counted as transfers.';
    }

    if (_matches(query, [
      r'\brecurring\b', r'\bsubscription', r'\bstanding order', r'\bregular payment',
      r'\brepeat(?:ing|ed)? payments?\b', r'\bmonthly payment pattern\b', r'\bautopay\b', r'\bmonthly subscription\b', r'මාසික ගෙවීම්', r'மாதாந்திர கட்டணம்',
    ])) {
      if (advanced != null) {
        final items = advanced.recurringPayments;
        if (items.isEmpty) {
          return 'No likely recurring payment pattern was detected. This does not prove that you have no subscriptions; transaction descriptions and history may be incomplete.';
        }
        final transfers = items.where((item) => item.kind == RecurringPaymentKind.recurringTransfer).length;
        final payments = items.length - transfers;
        return 'I found ${items.length} possible recurring pattern(s): ${payments} payment(s) and ${transfers} transfer(s). The estimated value of payment candidates expected in the next 30 days is LKR ${_formatCents(advanced.expectedRecurringPaymentsNext30DaysCents)}. These are candidates, not confirmed subscriptions or standing orders.';
      }
      if (snapshot.recurringExpenses.isEmpty) {
        return 'No likely recurring expense pattern was detected. This does not prove that you have no subscriptions; descriptions and transaction history may be incomplete.';
      }
      return 'I found ${snapshot.recurringExpenses.length} possible recurring expense pattern(s). Review them before treating them as subscriptions or bills.';
    }

    if (_matches(query, [
      r'\bunusual\b', r'\babnormal\b', r'\bsuspicious transaction\b',
      r'\bstrange transaction\b', r'\blarge transaction\b', r'අසාමාන්‍ය', r'வழக்கத்திற்கு மாறான',
      r'\bspike in spending\b', r'\boverspend(?:ing)?\b', r'\btoo much spending\b', r'\bhigh expense\b',
    ])) {
      if (advanced == null) {
        return 'Unusual-transaction analysis is not available in this view yet.';
      }
      if (advanced.unusualExpenses.isEmpty) {
        return 'No unusually large transactions were identified from the available category history. This is not fraud detection.';
      }
      final largest = advanced.unusualExpenses.first;
      return 'I found ${advanced.unusualExpenses.length} unusually large transaction(s) to review. The largest candidate is LKR ${_formatCents(largest.amountCents)} in ${largest.category}, about ${largest.multipleOfMedian.toStringAsFixed(1)} times that category’s median. This is a review prompt, not evidence of fraud or waste.';
    }

    if (_matches(query, [
      r'\bdebt\b', r'\bloan\b', r'\blease\b', r'\bcredit card\b',
      r'\bowe\b', r'\bborrow(?:ed|ing)?\b', r'\brepay(?:ment|ments)?\b',
      r'\bpay off\b', r'\binterest rate\b', r'\binstalments?\b', r'\binstallments?\b', r'\bwhat i owe\b', r'ණය', r'கடன்',
    ])) {
      if (snapshot.outstandingDebtCents == 0) {
        return 'No outstanding debt balance is recorded in your active financial accounts.';
      }
      if (advanced != null) {
        final debt = advanced.debt;
        if (debt.accountsMissingInterestRate > 0) {
          return 'Your recorded outstanding debt is LKR ${_formatCents(debt.totalOutstandingCents)}. Interest rates are missing for ${debt.accountsMissingInterestRate} account(s), so I will not rank repayment priorities or estimate a complete interest cost.';
        }
        final ranked = debt.accounts.where((account) => account.interestRateBps != null).toList()
          ..sort((a, b) => b.interestRateBps!.compareTo(a.interestRateBps!));
        final priority = ranked.isEmpty
            ? ''
            : ' The highest confirmed rate is ${ranked.first.name} at ${(ranked.first.interestRateBps! / 100).toStringAsFixed(2)}% per year.';
        return 'Your recorded outstanding debt is LKR ${_formatCents(debt.totalOutstandingCents)}. Estimated monthly interest from accounts with confirmed rates is LKR ${_formatCents(debt.estimatedMonthlyInterestCents)}.$priority These estimates depend on the rates and balances you entered.';
      }
      if (snapshot.accountsMissingInterestRate > 0) {
        return 'Your active accounts show LKR ${_formatCents(snapshot.outstandingDebtCents)} outstanding. Interest rates are missing for ${snapshot.accountsMissingInterestRate} account(s), so a reliable repayment priority cannot be calculated yet.';
      }
      return 'Your active accounts show LKR ${_formatCents(snapshot.outstandingDebtCents)} outstanding. A reliable payoff date requires a confirmed interest rate and payment plan.';
    }

    if (_matches(query, [
      r'\bforecast\b', r'\bnext month\b', r'\bmonth end\b', r'අනාගත වියදම්', r'முன்கணிப்பு',
      r'\bproject(?:ion|ed)?\b', r'\bexpected spending\b',
      r'\bhow much will i spend\b', r'\bhow much can i save\b',
    ])) {
      final income = snapshot.threeMonthAverageIncomeCents;
      final expenses = snapshot.threeMonthAverageExpenseCents;
      if (income == null || expenses == null) {
        return 'A run-rate estimate is not available yet. The Advisor needs records in each of the previous three complete calendar months.';
      }
      return 'The previous three complete months average LKR ${_formatCents(income)} income and LKR ${_formatCents(expenses)} expenses per month. The average recorded difference is LKR ${_formatCents(income - expenses)}. This is a historical run-rate, not a guaranteed forecast.';
    }

    final requestedCategories = _findCategories(query, snapshot.categoryExpenseCents.keys);
    if (requestedCategories.length > 1) {
      return 'I found more than one spending category in that question (${requestedCategories.join(', ')}). Ask about one category at a time so I do not combine figures incorrectly.';
    }
    final requestedCategory = requestedCategories.isEmpty ? null : requestedCategories.first;
    if (requestedCategory != null) {      if (_matches(query, [
        r'\blast month\b', r'\bprevious month\b', r'පසුගිය මාසය', r'கடந்த மாதம்',
      ])) {
        final total = snapshot.previousMonthCategoryExpenseCents[requestedCategory] ?? 0;
        return 'Last month, recorded expenses in $requestedCategory total LKR ${_formatCents(total)}.';
      }
      if (_matches(query, [
        r'\bthis month\b', r'\bcurrent month\b', r'\bmonth to date\b',
        r'මෙම මාසය', r'இந்த மாதம்',
      ])) {
        final total = snapshot.currentMonthCategoryExpenseCents[requestedCategory] ?? 0;
        return 'This month so far, recorded expenses in $requestedCategory total LKR ${_formatCents(total)}.';
      }
      final total = snapshot.categoryExpenseCents[requestedCategory] ?? 0;
      final matchingTrends = advanced?.spendingTrends.where((item) =>
          item.category.toLowerCase() == requestedCategory.toLowerCase()).toList() ?? [];
      final trend = matchingTrends.isEmpty ? null : matchingTrends.first;
      final comparison = trend == null
          ? ''
          : ' This month-to-date is LKR ${_formatCents(trend.currentMonthToDateCents)} versus LKR ${_formatCents(trend.previousMonthToDateCents)} for the same elapsed period last month.';
      return 'Recorded expenses in $requestedCategory total LKR ${_formatCents(total)} across the available history.$comparison';
    }

    if (_matches(query, [
      r'\bcompare spending\b', r'\bchanges? in spending\b', r'\bchanged in spending\b', r'\bspending trend\b', r'\bspending increased\b',
      r'\bspending decreased\b', r'\bspending up\b', r'\bspending down\b',
      r'\bmore than last month\b', r'\bless than last month\b',
      r'\bcategory trend\b', r'\bwhere am i spending more\b', r'වියදම් වෙනස', r'செலவு மாற்றம்',
    ])) {
      if (advanced == null || advanced.spendingTrends.isEmpty) {
        return 'There is not enough category history to compare your spending pace yet.';
      }
      final changed = advanced.spendingTrends.where((item) =>
          item.currentMonthToDateCents != item.previousMonthToDateCents).toList()
        ..sort((a, b) => (b.currentMonthToDateCents - b.previousMonthToDateCents)
            .compareTo(a.currentMonthToDateCents - a.previousMonthToDateCents));
      if (changed.isEmpty) return 'No difference was found between the available current-month and previous-month-to-date category totals.';
      final item = changed.first;
      final difference = item.currentMonthToDateCents - item.previousMonthToDateCents;
      final direction = difference > 0 ? 'higher' : 'lower';
      return 'The largest category movement is ${item.category}: this month-to-date is LKR ${_formatCents(item.currentMonthToDateCents)}, which is LKR ${_formatCents(difference.abs())} ${direction} than the same elapsed period last month. This is a partial-month comparison.';
    }

    if (_matches(query, [
      r'\blast month\b', r'\bprevious month\b', r'\blast month total', r'පසුගිය මාසය', r'கடந்த மாதம்',
    ])) {
      if (asksIncome && !asksExpenses) {
        return 'Last month, recorded income totalled LKR ${_formatCents(snapshot.previousMonthIncomeCents)}.';
      }
      if (asksExpenses && !asksIncome) {
        return 'Last month, recorded expenses totalled LKR ${_formatCents(snapshot.previousMonthExpenseCents)}.';
      }
      return 'Last month’s recorded totals were LKR ${_formatCents(snapshot.previousMonthIncomeCents)} income and LKR ${_formatCents(snapshot.previousMonthExpenseCents)} expenses.';
    }

    if (_matches(query, [
      r'\bthis month\b', r'\bcurrent month\b', r'\bmonth to date\b',
      r'\bso far this month\b', r'මෙම මාසය', r'இந்த மாதம்',
    ])) {
      if (asksIncome && !asksExpenses) {
        return 'This month so far, recorded income totals LKR ${_formatCents(snapshot.currentMonthIncomeCents)}.';
      }
      if (asksExpenses && !asksIncome) {
        return 'This month so far, recorded expenses total LKR ${_formatCents(snapshot.currentMonthExpenseCents)}.';
      }
      return 'This month’s recorded totals so far are LKR ${_formatCents(snapshot.currentMonthIncomeCents)} income and LKR ${_formatCents(snapshot.currentMonthExpenseCents)} expenses.';
    }

    if (_matches(query, [
      r'\blargest category\b', r'\btop spending category\b', r'\bhighest spending category\b',
      r'\bwhere (?:do|does) (?:i|my money) spend\b', r'\bwhere did my money go\b',
      r'\bwhat do i spend most on\b', r'\bmost expensive category\b', r'\bbiggest expense category\b', r'\bwhere does most of my money go\b',
    ])) {
      final category = snapshot.largestCategory;
      if (category == null) return 'There is not enough recorded expense data to identify a largest category.';
      return 'Your largest recorded expense category is $category, totalling LKR ${_formatCents(snapshot.largestCategoryCents)} across the available history.';
    }

    if (asksIncome && asksExpenses) {
      return 'Across all valid recorded transactions, income totals LKR ${_formatCents(snapshot.incomeCents)} and expenses total LKR ${_formatCents(snapshot.expenseCents)}. The recorded difference is LKR ${_formatCents(snapshot.netCents)}. This is not your bank balance or verified available cash.';
    }
    if (_matches(query, [
      r'\bincome\b', r'\bearn(?:ing|ings)?\b', r'\bsalary\b',
      r'\bmoney received\b', r'\bhow much did i make\b', r'ආදායම', r'வருமானம்',
    ])) {
      return 'Across all valid recorded transactions, income totals LKR ${_formatCents(snapshot.incomeCents)}.';
    }

    if (_matches(query, [
      r'\bspend(?:ing)?\b', r'\bexpenses?\b', r'\bpaid\b',
      r'\bpurchase\b', r'\bmoney out\b', r'\bhow much did i use\b', r'වියදම්', r'செலவு',
    ])) {
      return 'Across all valid recorded transactions, expenses total LKR ${_formatCents(snapshot.expenseCents)}.';
    }

    if (_matches(query, [
      r'\bsaving(?:s)?\b', r'\bcash flow\b', r'\bnet income\b',
      r'\bavailable money\b', r'\bhow much left\b', r'\bmoney remains\b', r'\bmoney remaining\b', r'\bwhat remains\b', r'\bfinancial position\b', r'ඉතිරි මුදල්', r'மீதமுள்ள பணம்',
    ])) {
      final ratio = snapshot.savingsRate == null
          ? 'unavailable'
          : '${(snapshot.savingsRate! * 100).toStringAsFixed(1)}%';
      return 'Across all valid recorded transactions, income minus expenses is LKR ${_formatCents(snapshot.netCents)}. The all-record net-to-income ratio is $ratio. This is not your bank balance or verified available cash.';
    }

    return 'I could not confidently match that question to the records. Try asking about income, expenses, a spending category, this month, last month, spending changes, bills due, overdue bills, debt, transfers, recurring payments, unusual transactions or a three-month run-rate. Answers use only records stored on this device.';
  }

  /// Resolve short temporal follow-ups without sending ledger context to a model.
  /// Only the immediately previous user question is reused; unsupported periods
  /// still reach the normal guard and are never answered with all-time totals.
  static String _resolveFollowUp(String question, String? previousQuestion) {
    final previous = previousQuestion?.trim();
    if (previous == null || previous.isEmpty) return question;
    final followUp = _normalise(question);
    final temporal = <String, List<String>>{
      'this month': [r'\bwhat about this month\b', r'\bhow about this month\b', r'\band this month\b', r'\bthis month then\b', r'මෙම මාසය ගැන', r'இந்த மாதம் பற்றி'],
      'last month': [r'\bwhat about last month\b', r'\bhow about last month\b', r'\band last month\b', r'\blast month then\b', r'පසුගිය මාසය ගැන', r'கடந்த மாதம் பற்றி'],
    };
    for (final entry in temporal.entries) {
      if (entry.value.any((pattern) => RegExp(pattern, caseSensitive: false).hasMatch(followUp))) {
        final base = previous
            .replaceAll(RegExp(r'\b(this|current|last|previous) month\b', caseSensitive: false), '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        return '$base ${entry.key}';
      }
    }
    return question;
  }
  static String _normalise(String value) => value
      .toLowerCase()
      // Preserve Sinhala and Tamil letters so local category matching works
      // for multilingual labels as well as English.
      .replaceAll(RegExp(r'[^a-z0-9\s\u0D80-\u0DFF\u0B80-\u0BFF]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool _matches(String query, List<String> patterns) =>
      patterns.any((pattern) => RegExp(pattern, caseSensitive: false).hasMatch(query));

  static List<String> _findCategories(String query, Iterable<String> categories) {
    final matches = categories.where((category) {
      final value = _normalise(category);
      if (value.length < 3) return false;
      return query == value ||
          query.startsWith('$value ') ||
          query.endsWith(' $value') ||
          query.contains(' $value ');
    }).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return matches;
  }
}
