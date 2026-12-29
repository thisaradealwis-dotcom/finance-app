import 'dart:math' as math;

import '../entry.dart';
import '../matching.dart';

enum PaymentCadence { weekly, fortnightly, monthly, quarterly, yearly }
enum RecurringPaymentKind { subscription, recurringBill, recurringPayment, recurringTransfer }

class RecurringPaymentCandidate {
  const RecurringPaymentCandidate({
    required this.merchant,
    this.sourceAccount = '',
    required this.category,
    required this.kind,
    required this.cadence,
    required this.occurrences,
    required this.typicalAmountCents,
    required this.minimumAmountCents,
    required this.maximumAmountCents,
    required this.lastPaymentDate,
    required this.nextExpectedDate,
    required this.confidence,
  });
  final String merchant;
  final String sourceAccount;
  final String category;
  final RecurringPaymentKind kind;
  final PaymentCadence cadence;
  final int occurrences;
  final int typicalAmountCents;
  final int minimumAmountCents;
  final int maximumAmountCents;
  final DateTime lastPaymentDate;
  final DateTime nextExpectedDate;
  final double confidence;
}

class TransferPair {
  const TransferPair(this.outgoing, this.incoming, this.daysApart);
  final Link outgoing;
  final Link incoming;
  int get amountCents => outgoing.cents;
  final int daysApart;
}

class TransferReviewCandidate {
  const TransferReviewCandidate({
    required this.id,
    required this.account,
    required this.description,
    required this.amountCents,
    required this.moneyIn,
    required this.date,
  });
  final String id;
  final String account;
  final String description;
  final int amountCents;
  final bool moneyIn;
  final DateTime date;
}

class TransferIntelligence {
  const TransferIntelligence({
    required this.confirmedLineCount,
    required this.pairs,
    required this.unpairedConfirmedCount,
    required this.outflowCents,
    required this.inflowCents,
    required this.reviewCandidates,
  });
  final int confirmedLineCount;
  final List<TransferPair> pairs;
  final int unpairedConfirmedCount;
  final int outflowCents;
  final int inflowCents;
  final List<TransferReviewCandidate> reviewCandidates;
}

class DebtAccountIntelligence {
  const DebtAccountIntelligence({
    required this.id,
    required this.name,
    required this.accountType,
    required this.outstandingCents,
    required this.interestRateBps,
    required this.estimatedMonthlyInterestCents,
    required this.monthlyPaymentCents,
    required this.currentMinimumPaymentCents,
    required this.estimatedPayoffMonths,
    required this.estimatedTotalInterestCents,
  });
  final String id;
  final String name;
  final String accountType;
  final int outstandingCents;
  final int? interestRateBps;
  final int? estimatedMonthlyInterestCents;
  final int? monthlyPaymentCents;
  final int? currentMinimumPaymentCents;
  final int? estimatedPayoffMonths;
  final int? estimatedTotalInterestCents;
}

class DebtIntelligence {
  const DebtIntelligence({
    required this.totalOutstandingCents,
    required this.scheduledMonthlyPaymentsCents,
    required this.currentCardMinimumsCents,
    required this.estimatedMonthlyInterestCents,
    required this.accountsMissingInterestRate,
    required this.accountsMissingPaymentAmount,
    required this.debtServiceRatio,
    required this.accounts,
  });
  final int totalOutstandingCents;
  final int scheduledMonthlyPaymentsCents;
  final int currentCardMinimumsCents;
  final int estimatedMonthlyInterestCents;
  final int accountsMissingInterestRate;
  final int accountsMissingPaymentAmount;
  final double? debtServiceRatio;
  final List<DebtAccountIntelligence> accounts;
}

class SpendingCategoryTrend {
  const SpendingCategoryTrend({
    required this.category,
    required this.currentMonthToDateCents,
    required this.previousMonthToDateCents,
    required this.threeMonthAverageCents,
    required this.projectedMonthEndCents,
    required this.aboveRecentAverage,
  });
  final String category;
  final int currentMonthToDateCents;
  final int previousMonthToDateCents;
  final int? threeMonthAverageCents;
  final int projectedMonthEndCents;
  final bool aboveRecentAverage;
}

class UnusualExpenseCandidate {
  const UnusualExpenseCandidate({
    required this.entryId,
    required this.merchant,
    required this.category,
    required this.date,
    required this.amountCents,
    required this.categoryMedianCents,
    required this.multipleOfMedian,
  });
  final String entryId;
  final String merchant;
  final String category;
  final DateTime date;
  final int amountCents;
  final int categoryMedianCents;
  final double multipleOfMedian;
}

class FinancialIntelligenceV2Insight {
  const FinancialIntelligenceV2Insight({
    required this.id,
    required this.title,
    required this.message,
    required this.severity,
    required this.evidence,
  });
  final String id;
  final String title;
  final String message;
  final String severity;
  final Map<String, int> evidence;
}

class FinancialIntelligenceV2Snapshot {
  const FinancialIntelligenceV2Snapshot({
    required this.recurringPayments,
    required this.expectedRecurringPaymentsNext30DaysCents,
    required this.expectedRecurringPaymentsNext30DaysCount,
    required this.expectedRecurringTransfersNext30DaysCents,
    required this.expectedRecurringTransfersNext30DaysCount,
    required this.transfers,
    required this.debt,
    required this.spendingTrends,
    required this.unusualExpenses,
    required this.insights,
    required this.invalidDateCount,
  });
  final List<RecurringPaymentCandidate> recurringPayments;
  final int expectedRecurringPaymentsNext30DaysCents;
  final int expectedRecurringPaymentsNext30DaysCount;
  final int expectedRecurringTransfersNext30DaysCents;
  final int expectedRecurringTransfersNext30DaysCount;
  final TransferIntelligence transfers;
  final DebtIntelligence debt;
  final List<SpendingCategoryTrend> spendingTrends;
  final List<UnusualExpenseCandidate> unusualExpenses;
  final List<FinancialIntelligenceV2Insight> insights;
  final int invalidDateCount;
}

/// Read-only, deterministic analysis. No guessed classification changes records.
class FinancialIntelligenceV2Engine {
  const FinancialIntelligenceV2Engine();

  FinancialIntelligenceV2Snapshot analyse({
    required List<Entry> entries,
    required List<Link> links,
    required List<Map<String, Object?>> accounts,
    required DateTime asOf,
  }) {
    final today = DateTime(asOf.year, asOf.month, asOf.day);
    final invalidDates = entries.where((e) => !e.deleted && !isValidEntryDate(e.date)).length;
    final transferIds = links
        .where((l) => l.status == 'transfer' && l.entryId.isNotEmpty)
        .map((l) => l.entryId)
        .toSet();
    final valid = <Entry>[];
    for (final entry in entries) {
      if (entry.deleted || transferIds.contains(entry.id) ||
          !isValidEntryDate(entry.date) || entry.amountCents <= 0) continue;
      final date = _date(entry.date);
      if (!date.isAfter(today)) valid.add(entry);
    }

    final recurring = _recurring(valid, links, today);
    final expected = recurring.where((item) {
      final days = item.nextExpectedDate.difference(today).inDays;
      return days >= 0 && days <= 30;
    }).toList();
    final expectedPayments = expected
        .where((item) => item.kind != RecurringPaymentKind.recurringTransfer)
        .toList();
    final expectedTransfers = expected
        .where((item) => item.kind == RecurringPaymentKind.recurringTransfer)
        .toList();
    final transfers = _transfers(links, valid);
    final debt = _debts(accounts, valid, today);
    final spending = _spending(valid, today);
    final insights = _insights(recurring, expected, transfers, debt, spending);

    return FinancialIntelligenceV2Snapshot(
      recurringPayments: List.unmodifiable(recurring),
      expectedRecurringPaymentsNext30DaysCents: expectedPayments.fold<int>(
        0, (sum, item) => sum + item.typicalAmountCents),
      expectedRecurringPaymentsNext30DaysCount: expectedPayments.length,
      expectedRecurringTransfersNext30DaysCents: expectedTransfers.fold<int>(
        0, (sum, item) => sum + item.typicalAmountCents),
      expectedRecurringTransfersNext30DaysCount: expectedTransfers.length,
      transfers: transfers,
      debt: debt,
      spendingTrends: List.unmodifiable(spending.trends),
      unusualExpenses: List.unmodifiable(spending.unusual),
      insights: List.unmodifiable(insights),
      invalidDateCount: invalidDates,
    );
  }

  List<RecurringPaymentCandidate> _recurring(
    List<Entry> entries,
    List<Link> links,
    DateTime today,
  ) {
    final records = <_RecurringRecord>[
      for (final entry in entries.where((e) => !e.isIncome))
        _RecurringRecord(
          date: entry.date,
          amountCents: entry.amountCents,
          note: entry.note,
          category: entry.category.trim().isEmpty ? 'Uncategorised' : entry.category.trim(),
        ),
      for (final link in links.where((l) =>
          l.status == 'transfer' && !l.moneyIn && l.cents > 0 && isValidEntryDate(l.date)))
        if (!_date(link.date).isAfter(today))
          _RecurringRecord(
            date: link.date,
            amountCents: link.cents,
            note: link.description,
            category: 'Account transfer',
            sourceAccount: link.account,
            isTransfer: true,
          ),
    ];
    final groups = <String, List<_RecurringRecord>>{};
    for (final record in records) {
      final merchant = _normaliseMerchant(record.note);
      if (merchant.length < 3) continue;
      final key = record.category.toLowerCase() + '|' +
          record.sourceAccount.toLowerCase() + '|' + merchant;
      groups.putIfAbsent(key, () => <_RecurringRecord>[]).add(record);
    }

    final result = <RecurringPaymentCandidate>[];
    for (final group in groups.values) {
      if (group.length < 3) continue;
      group.sort((a, b) => a.date.compareTo(b.date));
      final dates = group.map((item) => _date(item.date)).toList();
      final intervals = <int>[
        for (var i = 1; i < dates.length; i++) dates[i].difference(dates[i - 1]).inDays,
      ];
      final cadence = _detectCadence(intervals);
      if (cadence == null) continue;
      final amounts = group.map((item) => item.amountCents).toList()..sort();
      final median = _median(amounts);
      if (median <= 0) continue;
      final minimum = amounts.first;
      final maximum = amounts.last;
      final spread = (maximum - minimum) / median;
      final category = group.first.category;
      final isTransfer = group.first.isTransfer;
      final variableBill = category == 'Utilities' || category == 'Phone and internet';
      final spreadLimit = variableBill ? 0.55 : 0.25;
      if (spread > spreadLimit) continue;

      final labels = <String, int>{};
      for (final item in group) {
        final label = item.note.trim();
        if (label.isNotEmpty) labels[label] = (labels[label] ?? 0) + 1;
      }
      final sortedLabels = labels.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final merchant = sortedLabels.isEmpty ? category : sortedLabels.first.key;
      final isSubscription = RegExp(
        r'\b(subscription|membership|streaming|premium|renewal|monthly plan)\b',
        caseSensitive: false,
      ).hasMatch(merchant);
      final kind = isTransfer
          ? RecurringPaymentKind.recurringTransfer
          : isSubscription
              ? RecurringPaymentKind.subscription
              : (category == 'Rent' || category == 'Utilities' || category == 'Phone and internet')
                  ? RecurringPaymentKind.recurringBill
                  : RecurringPaymentKind.recurringPayment;
      final cadenceScore = _cadenceConsistency(intervals, cadence);
      final amountScore = (1 - spread / (spreadLimit + 0.0001)).clamp(0.0, 1.0).toDouble();
      final historyScore = math.min(1.0, group.length / 6.0);
      final confidence = (0.55 * cadenceScore + 0.25 * amountScore + 0.20 * historyScore)
          .clamp(0.0, 0.99).toDouble();
      if (confidence < 0.70) continue;
      final last = dates.last;
      result.add(RecurringPaymentCandidate(
        merchant: merchant,
        sourceAccount: group.first.sourceAccount,
        category: category,
        kind: kind,
        cadence: cadence,
        occurrences: group.length,
        typicalAmountCents: median,
        minimumAmountCents: minimum,
        maximumAmountCents: maximum,
        lastPaymentDate: last,
        nextExpectedDate: last.add(Duration(days: _median(intervals))),
        confidence: confidence,
      ));
    }
    result.sort((a, b) => b.confidence.compareTo(a.confidence));
    return result.take(20).toList();
  }

  TransferIntelligence _transfers(List<Link> links, List<Entry> entries) {
    final confirmed = links.where((l) =>
        l.status == 'transfer' && l.cents > 0 && isValidEntryDate(l.date)).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final incomingByAmountAndDay = <int, Map<int, List<Link>>>{};
    for (final incoming in confirmed.where((link) => link.moneyIn)) {
      final day = _dayIndex(incoming.date);
      final byDay = incomingByAmountAndDay.putIfAbsent(
        incoming.cents,
        () => <int, List<Link>>{},
      );
      byDay.putIfAbsent(day, () => <Link>[]).add(incoming);
    }
    final pairedIds = <String>{};
    final pairs = <TransferPair>[];
    for (final outgoing in confirmed.where((link) => !link.moneyIn)) {
      if (pairedIds.contains(outgoing.id)) continue;
      final outgoingDay = _dayIndex(outgoing.date);
      final byDay = incomingByAmountAndDay[outgoing.cents];
      if (byDay == null) continue;
      final possible = <Link>[];
      for (var offset = -3; offset <= 3; offset++) {
        for (final incoming in byDay[outgoingDay + offset] ?? const <Link>[]) {
          if (!pairedIds.contains(incoming.id) && incoming.account != outgoing.account) {
            possible.add(incoming);
          }
        }
      }
      if (possible.isEmpty) continue;
      possible.sort((a, b) {
        final days = (_dayIndex(a.date) - outgoingDay).abs()
            .compareTo((_dayIndex(b.date) - outgoingDay).abs());
        if (days != 0) return days;
        final ar = outgoing.ref.isNotEmpty && outgoing.ref == a.ref ? 0 : 1;
        final br = outgoing.ref.isNotEmpty && outgoing.ref == b.ref ? 0 : 1;
        return ar.compareTo(br);
      });
      final bestDays = (_dayIndex(possible.first.date) - outgoingDay).abs();
      final bestRef = outgoing.ref.isNotEmpty && outgoing.ref == possible.first.ref;
      final ties = possible.where((candidate) {
        final days = (_dayIndex(candidate.date) - outgoingDay).abs();
        final ref = outgoing.ref.isNotEmpty && outgoing.ref == candidate.ref;
        return days == bestDays && ref == bestRef;
      }).length;
      if (ties != 1) continue;
      pairedIds.addAll([outgoing.id, possible.first.id]);
      pairs.add(TransferPair(outgoing, possible.first, bestDays));
    }

    final transferWords = RegExp(
      r'\b(transfer|transferred|funds sent|funds received|own account|cefts|slips)\b|මාරු|හුවමාරු|பரிமாற்றம்',
      caseSensitive: false,
    );
    final review = <TransferReviewCandidate>[];
    for (final link in links) {
      if (link.status == 'transfer' || link.status == 'cancelled' || link.status == 'ignored' ||
          !isValidEntryDate(link.date) ||
          !transferWords.hasMatch(link.description)) continue;
      review.add(TransferReviewCandidate(
        id: link.id, account: link.account, description: link.description,
        amountCents: link.cents, moneyIn: link.moneyIn, date: _date(link.date),
      ));
    }
    final linkedIds = links.map((l) => l.entryId).where((id) => id.isNotEmpty).toSet();
    for (final entry in entries) {
      if (linkedIds.contains(entry.id) ||
          (entry.isIncome && entry.category != 'Other income') ||
          !transferWords.hasMatch(entry.note)) continue;
      review.add(TransferReviewCandidate(
        id: entry.id, account: 'Unspecified account', description: entry.note,
        amountCents: entry.amountCents, moneyIn: entry.isIncome, date: _date(entry.date),
      ));
    }
    return TransferIntelligence(
      confirmedLineCount: confirmed.length,
      pairs: List.unmodifiable(pairs),
      unpairedConfirmedCount: confirmed.length - pairedIds.length,
      outflowCents: confirmed.where((l) => !l.moneyIn)
          .fold<int>(0, (sum, l) => sum + l.cents),
      inflowCents: confirmed.where((l) => l.moneyIn)
          .fold<int>(0, (sum, l) => sum + l.cents),
      reviewCandidates: List.unmodifiable(review.take(20)),
    );
  }

  DebtIntelligence _debts(
    List<Map<String, Object?>> accounts,
    List<Entry> entries,
    DateTime today,
  ) {
    final active = accounts.where((a) => a['active'] is num && (a['active'] as num) == 1);
    final result = <DebtAccountIntelligence>[];
    var total = 0, scheduled = 0, minimums = 0, interestTotal = 0;
    var missingRate = 0, missingPayment = 0;
    var allLoanPaymentsKnown = true;
    var hasLoanOrLease = false;

    for (final account in active) {
      final balance = _asInt(account['outstanding_cents']);
      if (balance <= 0) continue;
      final type = account['account_type'] as String? ?? 'unknown';
      total += balance;
      final rawRate = account['interest_rate_bps'];
      final rate = rawRate is num && rawRate >= 0 && rawRate <= 100000 ? rawRate.toInt() : null;
      if (rate == null) missingRate++;
      final monthlyInterest = rate == null ? null : (balance * rate / 120000).round();
      if (monthlyInterest != null) interestTotal += monthlyInterest;
      final rawPayment = account['monthly_payment_cents'];
      final payment = rawPayment is num && rawPayment > 0 ? rawPayment.toInt() : null;
      final rawMinimum = account['minimum_payment_cents'];
      final minimum = type == 'creditCard' && rawMinimum is num && rawMinimum >= 0
          ? rawMinimum.toInt() : null;
      if (type == 'creditCard') {
        if (minimum != null) minimums += minimum;
      } else if (type == 'loan' || type == 'lease') {
        hasLoanOrLease = true;
        if (payment == null) {
          missingPayment++;
          allLoanPaymentsKnown = false;
        } else {
          scheduled += payment;
        }
      }
      final payoff = (type == 'loan' || type == 'lease') && payment != null && rate != null
          ? _payoff(balance, payment, rate) : null;
      result.add(DebtAccountIntelligence(
        id: account['id'] as String? ?? '',
        name: account['name'] as String? ?? 'Debt account',
        accountType: type,
        outstandingCents: balance,
        interestRateBps: rate,
        estimatedMonthlyInterestCents: monthlyInterest,
        monthlyPaymentCents: type == 'creditCard' ? null : payment,
        currentMinimumPaymentCents: minimum,
        estimatedPayoffMonths: payoff?.months,
        estimatedTotalInterestCents: payoff?.interestCents,
      ));
    }
    final averageIncome = _threeMonthIncome(entries, today);
    final ratio = averageIncome != null && allLoanPaymentsKnown && hasLoanOrLease
        ? scheduled / averageIncome : null;
    result.sort((a, b) {
      if (a.interestRateBps == null && b.interestRateBps == null) {
        return b.outstandingCents.compareTo(a.outstandingCents);
      }
      if (a.interestRateBps == null) return 1;
      if (b.interestRateBps == null) return -1;
      return b.interestRateBps!.compareTo(a.interestRateBps!);
    });
    return DebtIntelligence(
      totalOutstandingCents: total,
      scheduledMonthlyPaymentsCents: scheduled,
      currentCardMinimumsCents: minimums,
      estimatedMonthlyInterestCents: interestTotal,
      accountsMissingInterestRate: missingRate,
      accountsMissingPaymentAmount: missingPayment,
      debtServiceRatio: ratio,
      accounts: List.unmodifiable(result),
    );
  }

  _Payoff? _payoff(int balance, int payment, int annualRateBps) {
    final rate = annualRateBps / 120000;
    if (payment <= (balance * rate).round()) return null;
    return _simulatePayoff(balance, payment, rate, 600);
  }

  _Payoff? _simulatePayoff(int balance, int payment, double rate, int maxMonths) {
    var remaining = balance, interestTotal = 0, months = 0;
    while (remaining > 0 && months < maxMonths) {
      final interest = (remaining * rate).round();
      final principal = payment - interest;
      if (principal <= 0) return null;
      interestTotal += interest;
      remaining -= math.min(remaining, principal);
      months++;
    }
    return remaining == 0 ? _Payoff(months, interestTotal) : null;
  }

  _Spending _spending(List<Entry> entries, DateTime today) {
    final currentKey = _monthKey(today);
    final previousDate = DateTime(today.year, today.month - 1);
    final previousKey = _monthKey(previousDate);
    final previousCutoff = math.min(today.day, DateTime(previousDate.year, previousDate.month + 1, 0).day);
    final byCategoryMonth = <String, Map<String, int>>{};
    final expenseMonths = <String>{};
    final byCategory = <String, List<Entry>>{};
    for (final entry in entries.where((e) => !e.isIncome)) {
      final category = entry.category.trim().isEmpty ? 'Uncategorised' : entry.category.trim();
      final month = _monthKey(_date(entry.date));
      final map = byCategoryMonth.putIfAbsent(month, () => <String, int>{});
      map[category] = (map[category] ?? 0) + entry.amountCents;
      expenseMonths.add(month);
      byCategory.putIfAbsent(category, () => <Entry>[]).add(entry);
    }
    final previousThree = List.generate(3, (i) => DateTime(today.year, today.month - i - 1));
    final enoughHistory = previousThree.every((d) => expenseMonths.contains(_monthKey(d)));
    final trends = <SpendingCategoryTrend>[];
    for (final category in byCategory.keys) {
      final current = entries.where((e) => !e.isIncome && (e.category.trim().isEmpty ? 'Uncategorised' : e.category.trim()) == category &&
          _monthKey(_date(e.date)) == currentKey && _date(e.date).day <= today.day)
          .fold<int>(0, (sum, e) => sum + e.amountCents);
      final previous = entries.where((e) => !e.isIncome && (e.category.trim().isEmpty ? 'Uncategorised' : e.category.trim()) == category &&
          _monthKey(_date(e.date)) == previousKey && _date(e.date).day <= previousCutoff)
          .fold<int>(0, (sum, e) => sum + e.amountCents);
      final average = enoughHistory
          ? previousThree.fold<int>(0, (sum, d) => sum + (byCategoryMonth[_monthKey(d)]?[category] ?? 0)) ~/ 3
          : null;
      final projected = today.day > 0 ? (current * _daysInMonth(today) / today.day).round() : current;
      trends.add(SpendingCategoryTrend(
        category: category,
        currentMonthToDateCents: current,
        previousMonthToDateCents: previous,
        threeMonthAverageCents: average,
        projectedMonthEndCents: projected,
        aboveRecentAverage: average != null && average > 0 &&
            projected > average * 1.20 && projected - average >= 5000,
      ));
    }
    trends.sort((a, b) => b.currentMonthToDateCents.compareTo(a.currentMonthToDateCents));

    final unusual = <UnusualExpenseCandidate>[];
    for (final group in byCategory.entries) {
      if (group.value.length < 6) continue;
      final amounts = group.value.map((e) => e.amountCents).toList()..sort();
      final median = _median(amounts);
      if (median <= 0) continue;
      final deviations = amounts.map((v) => (v - median).abs()).toList()..sort();
      final mad = _median(deviations);
      final threshold = mad == 0
          ? math.max(median * 3, median + 5000)
          : math.max(median * 2, median + (3 * 1.4826 * mad).round());
      for (final entry in group.value.where((e) => e.amountCents > threshold)) {
        unusual.add(UnusualExpenseCandidate(
          entryId: entry.id,
          merchant: entry.note.trim().isEmpty ? group.key : entry.note.trim(),
          category: group.key,
          date: _date(entry.date),
          amountCents: entry.amountCents,
          categoryMedianCents: median,
          multipleOfMedian: entry.amountCents / median,
        ));
      }
    }
    unusual.sort((a, b) => b.amountCents.compareTo(a.amountCents));
    return _Spending(trends, unusual.take(15).toList());
  }

  List<FinancialIntelligenceV2Insight> _insights(
    List<RecurringPaymentCandidate> recurring,
    List<RecurringPaymentCandidate> expected,
    TransferIntelligence transfers,
    DebtIntelligence debt,
    _Spending spending,
  ) {
    final result = <FinancialIntelligenceV2Insight>[];
    final paymentCandidates = recurring
        .where((item) => item.kind != RecurringPaymentKind.recurringTransfer)
        .toList();
    final transferCandidates = recurring
        .where((item) => item.kind == RecurringPaymentKind.recurringTransfer)
        .toList();
    final expectedPayments = expected
        .where((item) => item.kind != RecurringPaymentKind.recurringTransfer);
    final expectedTransfers = expected
        .where((item) => item.kind == RecurringPaymentKind.recurringTransfer);
    if (paymentCandidates.isNotEmpty) {
      result.add(FinancialIntelligenceV2Insight(
        id: 'recurring-payment-candidates',
        title: 'Recurring payments to review',
        message: 'Repeated payment patterns were detected. Confirm whether they are subscriptions, bills or ordinary purchases.',
        severity: 'info',
        evidence: {
          'candidate_count': paymentCandidates.length,
          'occurrence_count': paymentCandidates.fold<int>(0, (s, e) => s + e.occurrences),
          'expected_next_30_days_cents': expectedPayments.fold<int>(0, (s, e) => s + e.typicalAmountCents),
        },
      ));
    }
    if (transferCandidates.isNotEmpty) {
      result.add(FinancialIntelligenceV2Insight(
        id: 'recurring-transfer-candidates',
        title: 'Recurring transfers to review',
        message: 'Repeated outgoing transfer patterns were detected. Confirm whether these are standing orders or regular account movements.',
        severity: 'info',
        evidence: {
          'transfer_candidate_count': transferCandidates.length,
          'transfer_occurrence_count': transferCandidates.fold<int>(0, (s, e) => s + e.occurrences),
          'expected_transfer_30_days_cents': expectedTransfers.fold<int>(0, (s, e) => s + e.typicalAmountCents),
          'expected_transfer_count': expectedTransfers.length,
        },
      ));
    }
    if (transfers.confirmedLineCount > 0) {
      result.add(FinancialIntelligenceV2Insight(
        id: 'confirmed-account-transfers',
        title: 'Confirmed account transfers',
        message: 'Only statement lines explicitly marked as transfers are included here.',
        severity: 'info',
        evidence: {
          'confirmed_lines': transfers.confirmedLineCount,
          'paired_transfers': transfers.pairs.length,
          'unpaired_lines': transfers.unpairedConfirmedCount,
          'outflow_cents': transfers.outflowCents,
          'inflow_cents': transfers.inflowCents,
        },
      ));
    }
    if (transfers.reviewCandidates.isNotEmpty) {
      result.add(FinancialIntelligenceV2Insight(
        id: 'possible-transfer-review',
        title: 'Possible transfers need review',
        message: 'Some descriptions look transfer-related but have not been reclassified.',
        severity: 'warning',
        evidence: {'review_candidates': transfers.reviewCandidates.length},
      ));
    }
    if (debt.totalOutstandingCents > 0) {
      result.add(FinancialIntelligenceV2Insight(
        id: 'debt-position-summary',
        title: 'Outstanding debt position',
        message: 'Debt balances and known payment information are summarised from active accounts.',
        severity: debt.accountsMissingInterestRate > 0 ? 'warning' : 'info',
        evidence: {
          'outstanding_cents': debt.totalOutstandingCents,
          'monthly_interest_cents': debt.estimatedMonthlyInterestCents,
          'scheduled_monthly_payment_cents': debt.scheduledMonthlyPaymentsCents,
          'missing_interest_rates': debt.accountsMissingInterestRate,
          'missing_payment_amounts': debt.accountsMissingPaymentAmount,
        },
      ));
    }
    if (spending.unusual.isNotEmpty) {
      result.add(FinancialIntelligenceV2Insight(
        id: 'unusual-expense-amounts',
        title: 'Unusual expense amounts to review',
        message: 'Some transactions are high compared with category history. This is not fraud detection.',
        severity: 'warning',
        evidence: {'unusual_count': spending.unusual.length},
      ));
    }
    final above = spending.trends.where((item) => item.aboveRecentAverage).length;
    if (above > 0) {
      result.add(FinancialIntelligenceV2Insight(
        id: 'spending-pace-above-average',
        title: 'Spending is pacing above recent averages',
        message: 'The month-end pace estimate is above the previous three complete-month average in some categories.',
        severity: 'warning',
        evidence: {'categories_above_average': above},
      ));
    }
    return result;
  }

  PaymentCadence? _detectCadence(List<int> intervals) {
    if (intervals.length < 2 || intervals.any((v) => v <= 0)) return null;
    final options = <(PaymentCadence, int, int)>[
      (PaymentCadence.weekly, 5, 9),
      (PaymentCadence.fortnightly, 11, 17),
      (PaymentCadence.monthly, 25, 35),
      (PaymentCadence.quarterly, 80, 100),
      (PaymentCadence.yearly, 345, 385),
    ];
    final median = _median(intervals);
    (PaymentCadence, int, int)? best;
    var ratio = 0.0;
    for (final option in options) {
      final count = intervals.where((v) => v >= option.$2 && v <= option.$3).length;
      final candidateRatio = count / intervals.length;
      if (candidateRatio > ratio && median >= option.$2 && median <= option.$3) {
        ratio = candidateRatio;
        best = option;
      }
    }
    return ratio >= 0.70 ? best?.$1 : null;
  }

  double _cadenceConsistency(List<int> intervals, PaymentCadence cadence) {
    final range = switch (cadence) {
      PaymentCadence.weekly => (5, 9),
      PaymentCadence.fortnightly => (11, 17),
      PaymentCadence.monthly => (25, 35),
      PaymentCadence.quarterly => (80, 100),
      PaymentCadence.yearly => (345, 385),
    };
    return intervals.where((v) => v >= range.$1 && v <= range.$2).length / intervals.length;
  }

  int? _threeMonthIncome(List<Entry> entries, DateTime today) {
    final months = List.generate(3, (i) => _monthKey(DateTime(today.year, today.month - i - 1)));
    final totals = <String, int>{};
    for (final entry in entries.where((e) => e.isIncome)) {
      final month = _monthKey(_date(entry.date));
      totals[month] = (totals[month] ?? 0) + entry.amountCents;
    }
    if (!months.every(totals.containsKey)) return null;
    return months.fold<int>(0, (sum, month) => sum + totals[month]!) ~/ 3;
  }

  String _normaliseMerchant(String value) => value.toLowerCase()
      .replaceAll(RegExp(r'\b(lkr|rs|debit|credit|purchase|payment|pos|card|txn|transaction|ref|id)\b'), ' ')
      .replaceAll(RegExp(r'\d+'), ' ')
      .replaceAll(',', ' ')
      .replaceAll('.', ' ')
      .replaceAll(':', ' ')
      .replaceAll(';', ' ')
      .replaceAll('/', ' ')
      .replaceAll('-', ' ')
      .replaceAll('_', ' ')
      .replaceAll('(', ' ')
      .replaceAll(')', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  DateTime _date(String value) {
    final p = value.split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2]);
  }

  int _dayIndex(String value) {
    final parts = value.split('-').map(int.parse).toList();
    return DateTime.utc(parts[0], parts[1], parts[2]).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
  }

  String _monthKey(DateTime date) =>
      date.year.toString().padLeft(4, '0') + '-' + date.month.toString().padLeft(2, '0');

  int _daysInMonth(DateTime date) => DateTime(date.year, date.month + 1, 0).day;

  int _median(List<int> values) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    final middle = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[middle]
        : ((sorted[middle - 1] + sorted[middle]) / 2).round();
  }

  int _asInt(Object? value) => value is num ? value.toInt() : 0;
}

class _RecurringRecord {
  const _RecurringRecord({
    required this.date,
    required this.amountCents,
    required this.note,
    required this.category,
    this.sourceAccount = '',
    this.isTransfer = false,
  });

  final String date;
  final int amountCents;
  final String note;
  final String category;
  final String sourceAccount;
  final bool isTransfer;
}

class _Payoff {
  const _Payoff(this.months, this.interestCents);
  final int months;
  final int interestCents;
}

class _Spending {
  const _Spending(this.trends, this.unusual);
  final List<SpendingCategoryTrend> trends;
  final List<UnusualExpenseCandidate> unusual;
}
