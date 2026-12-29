import 'package:flutter/material.dart';

import '../ai/financial_intelligence.dart';
import '../ai/financial_intelligence_v2.dart';
import '../ai/gemini_nano_service.dart';
import '../ai/litert_lm_service.dart';
import '../ai/financial_question_service.dart';
import '../due.dart';
import '../entry.dart';
import '../matching.dart';
import '../store.dart';

class FinancialAdvisorScreen extends StatefulWidget {
  const FinancialAdvisorScreen({super.key, required this.store});

  final Store store;

  @override
  State<FinancialAdvisorScreen> createState() => _FinancialAdvisorScreenState();
}

class _FinancialAdvisorScreenState extends State<FinancialAdvisorScreen> {
  late Future<FinancialSnapshot> _data;
  late Future<FinancialIntelligenceV2Snapshot> _advancedData;
  List<Entry> _loadedEntries = const [];
  List<Due> _loadedDues = const [];
  List<Link> _loadedLinks = const [];
  List<Map<String, Object?>> _loadedAccounts = const [];
  late Future<String> _modelStatus;
  late Future<String> _liteRtStatus;
  final GeminiNanoService _nano = GeminiNanoService();
  final LiteRtLmService _liteRt = LiteRtLmService();
  final FinancialQuestionService _questionService = const FinancialQuestionService();
  final TextEditingController _questionController = TextEditingController();
  String? _questionAnswer;
  String? _explanation;
  bool _explaining = false;
  bool _downloading = false;
  bool _selectingLiteRtModel = false;
  bool _explainingWithLiteRt = false;
  bool _answering = false;
  String? _liteRtExplanation;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _data = _load();
    _advancedData = _loadAdvanced();
    _modelStatus = _nano.status();
    _liteRtStatus = _liteRt.status();
  }

  Future<void> _refreshData() async {
    setState(_refresh);
    try {
      await Future.wait([_data, _advancedData, _modelStatus, _liteRtStatus]);
    } catch (_) {
      // The page displays a recoverable error state below.
    }
  }

  Future<FinancialSnapshot> _load() async {
    final values = await Future.wait([
      widget.store.all(),
      widget.store.unpaidDues(),
      widget.store.financialAccounts(),
      widget.store.links(),
    ]);
    _loadedEntries = values[0] as List<Entry>;
    _loadedDues = values[1] as List<Due>;
    _loadedAccounts = values[2] as List<Map<String, Object?>>;
    _loadedLinks = values[3] as List<Link>;
    return const FinancialIntelligenceEngine().analyse(
      entries: _loadedEntries,
      dues: _loadedDues,
      accounts: _loadedAccounts,
      asOf: DateTime.now(),
    );
  }

  Future<FinancialIntelligenceV2Snapshot> _loadAdvanced() async {
    await _data;
    return const FinancialIntelligenceV2Engine().analyse(
      entries: _loadedEntries,
      links: _loadedLinks,
      accounts: _loadedAccounts,
      asOf: DateTime.now(),
    );
  }

  String _day(DateTime date) => date.toIso8601String().substring(0, 10);

  String _cadenceLabel(PaymentCadence cadence) => switch (cadence) {
        PaymentCadence.weekly => 'Weekly',
        PaymentCadence.fortnightly => 'Fortnightly',
        PaymentCadence.monthly => 'Monthly',
        PaymentCadence.quarterly => 'Quarterly',
        PaymentCadence.yearly => 'Yearly',
      };

  String _kindLabel(RecurringPaymentKind kind) => switch (kind) {
        RecurringPaymentKind.subscription => 'Subscription candidate',
        RecurringPaymentKind.recurringBill => 'Recurring bill candidate',
        RecurringPaymentKind.recurringPayment => 'Recurring payment candidate',
        RecurringPaymentKind.recurringTransfer => 'Recurring transfer candidate',
      };

  Widget _advancedIntelligence() => FutureBuilder<FinancialIntelligenceV2Snapshot>(
        future: _advancedData,
        builder: (context, result) {
          if (result.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (result.hasError || result.data == null) {
            return const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Text('Expanded financial intelligence is temporarily unavailable. Existing recorded totals remain available above.'),
              ),
            );
          }
          final data = result.data!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 20),
              const Text('Financial Intelligence',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
              const Text('These are local, evidence-based estimates. Pattern matches require your review; the app does not automatically reclassify transactions.'),
              if (data.recurringPayments.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Recurring payments, subscriptions and transfers',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                _metric('Likely recurring payments next 30 days',
                    data.expectedRecurringPaymentsNext30DaysCents),
                _metric('Likely recurring outgoing transfers next 30 days',
                    data.expectedRecurringTransfersNext30DaysCents),
                Text('${data.expectedRecurringPaymentsNext30DaysCount} payment candidate(s) and ${data.expectedRecurringTransfersNext30DaysCount} transfer candidate(s) are expected in the next 30 days. Payment candidates may overlap with bills already recorded below.'),
                for (final item in data.recurringPayments)
                  Card(
                    child: ListTile(
                      title: Text(item.merchant),
                      subtitle: Text(
                        '${_kindLabel(item.kind)} · ${item.category} · ${_cadenceLabel(item.cadence)}'
                        '${item.sourceAccount.isEmpty ? '' : ' · From ${item.sourceAccount}'} · '
                        '${item.occurrences} occurrences · ${(item.confidence * 100).round()}% pattern confidence\n'
                        'Last: ${_day(item.lastPaymentDate)} · Next expected: ${_day(item.nextExpectedDate)}\n'
                        'Range: ${_money(item.minimumAmountCents)}–${_money(item.maximumAmountCents)}',
                      ),
                      trailing: Text(_money(item.typicalAmountCents)),
                    ),
                  ),
              ] else
                const Text('No reliable recurring-payment or transfer pattern found yet. Three or more similarly timed transactions are required.'),
              const SizedBox(height: 12),
              const Text('Transfers between accounts',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              _metricText('Confirmed transfer pairs', '${data.transfers.pairs.length.toString()}'),
              _metric('Confirmed transfer outflow', data.transfers.outflowCents),
              _metric('Confirmed transfer inflow', data.transfers.inflowCents),
              _metricText('Unpaired confirmed transfer lines',
                  data.transfers.unpairedConfirmedCount.toString()),
              if (data.transfers.reviewCandidates.isNotEmpty) ...[
                const Text('Possible transfers awaiting review'),
                for (final item in data.transfers.reviewCandidates)
                  Card(
                    child: ListTile(
                      title: Text(item.description),
                      subtitle: Text('${item.account} · ${_day(item.date)} · ${item.moneyIn ? 'Money in' : 'Money out'}'),
                      trailing: Text(_money(item.amountCents)),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              const Text('Debt and repayment position',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              _metric('Total outstanding debt', data.debt.totalOutstandingCents),
              _metric('Estimated monthly interest (confirmed rates only)', data.debt.estimatedMonthlyInterestCents),
              _metric('Scheduled loan/lease payments', data.debt.scheduledMonthlyPaymentsCents),
              _metric('Current card minimum payments', data.debt.currentCardMinimumsCents),
              _metricText('Loan/lease payment to income ratio',
                  data.debt.debtServiceRatio == null
                      ? null
                      : (data.debt.debtServiceRatio! * 100).toStringAsFixed(1),
                  suffix: data.debt.debtServiceRatio == null ? '' : '%'),
              if (data.debt.accounts.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('No active loans, leases or credit-card balances have been recorded. Add an account to see debt analysis here.'),
                ),
              if (data.debt.accounts.isNotEmpty)
                for (final account in data.debt.accounts)
                  Card(
                    child: ListTile(
                      title: Text(account.name),
                      subtitle: Text(
                        '${account.accountType} · Rate: ${account.interestRateBps == null ? 'not confirmed' : (account.interestRateBps! / 100).toStringAsFixed(2) + '%'}'
                        '${account.estimatedMonthlyInterestCents == null ? '' : '\nEstimated monthly interest: ${_money(account.estimatedMonthlyInterestCents!)}'}'
                        '${account.monthlyPaymentCents == null ? '' : '\nScheduled payment: ${_money(account.monthlyPaymentCents!)}'}'
                        '${account.currentMinimumPaymentCents == null ? '' : '\nCurrent card minimum: ${_money(account.currentMinimumPaymentCents!)}'}'
                        '${account.estimatedPayoffMonths == null ? '' : '\nEstimated payoff: ${account.estimatedPayoffMonths} months (fixed payment/rate; no fees or new borrowing assumed)'}',
                      ),
                      trailing: Text(_money(account.outstandingCents)),
                    ),
                  ),
              Text('Interest and payoff figures are estimates using the recorded balance, confirmed APR and fixed payment. Fees, rate changes, payment timing and new borrowing are not modelled.'),
              if (data.debt.accountsMissingInterestRate > 0 ||
                  data.debt.accountsMissingPaymentAmount > 0)
                Text('Missing confirmed rates: ${data.debt.accountsMissingInterestRate}. Missing loan/lease payment amounts: ${data.debt.accountsMissingPaymentAmount}. Incomplete data limits repayment estimates.'),
              const SizedBox(height: 12),
              const Text('Spending trends and budget pressure',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              if (data.spendingTrends.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Spending trends will appear after transactions have been recorded across enough dates and categories.'),
                ),
              for (final trend in data.spendingTrends.take(10))
                Card(
                  child: ListTile(
                    title: Text(trend.category),
                    subtitle: Text(
                      'This month to date: ${_money(trend.currentMonthToDateCents)} · Previous month to same day: ${_money(trend.previousMonthToDateCents)}'
                      '${trend.threeMonthAverageCents == null ? '' : '\n3-month average: ${_money(trend.threeMonthAverageCents!)} · Projected month-end: ${_money(trend.projectedMonthEndCents)}'}'
                      '${trend.aboveRecentAverage ? '\nPacing above recent average — review this category.' : ''}',
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              const Text('Unusual expense amounts',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const Text('These amounts are unusually high against the recorded category history. This is not fraud detection.'),
              if (data.unusualExpenses.isEmpty)
                const Text('No unusual expense amounts were detected with the current sample sizes.')
              else
                for (final item in data.unusualExpenses)
                  Card(
                    child: ListTile(
                      title: Text(item.merchant),
                      subtitle: Text('${item.category} · ${_day(item.date)} · Category median: ${_money(item.categoryMedianCents)} · ${item.multipleOfMedian.toStringAsFixed(1)}× median'),
                      trailing: Text(_money(item.amountCents)),
                    ),
                  ),
              const SizedBox(height: 8),
              for (final insight in data.insights)
                Card(
                  child: ListTile(
                    title: Text(insight.title),
                    subtitle: Text(insight.message),
                    trailing: Text(insight.severity.toUpperCase()),
                  ),
                ),
              Text(
                'Expanded analysis excluded ${data.invalidDateCount} active records with invalid dates. Confirmed transfers come only from statement lines marked as transfers. Recurrence and unusual-spending results are review candidates, not automatic decisions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          );
        },
      );

  String _money(int cents) => 'LKR ${formatCents(cents)}';

  Future<void> _download() async {
    setState(() {
      _downloading = true;
    });
    final result = await _nano.download();
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _modelStatus = Future<String>.value(
        result == 'available' ? 'available' : 'unavailable',
      );
    });
  }

  Future<void> _explain(List<FinancialInsight> insights) async {
    setState(() {
      _explaining = true;
      _explanation = null;
    });
    var combined = List<FinancialInsight>.from(insights);
    try {
      final advanced = await _advancedData;
      combined.addAll(advanced.insights.map((item) => FinancialInsight(
        id: item.id,
        title: item.title,
        message: item.message,
        severity: item.severity,
        confidence: 0.75,
        evidence: item.evidence,
      )));
    } catch (_) {
      // The base offline analysis remains explainable if the expanded read fails.
    }
    final explanation = await _nano.explain(combined);
    if (!mounted) return;
    setState(() {
      _explaining = false;
      _explanation = explanation ??
          'Gemini Nano could not generate an explanation. The locally calculated analysis remains available above.';
    });
  }

  Future<void> _selectLiteRtModel() async {
    setState(() => _selectingLiteRtModel = true);
    final selected = await _liteRt.selectModel();
    if (!mounted) return;
    setState(() {
      _selectingLiteRtModel = false;
      _liteRtStatus = _liteRt.status();
      if (selected) _liteRtExplanation = null;
    });
  }

  Future<void> _explainWithLiteRt(List<FinancialInsight> insights) async {
    setState(() {
      _explainingWithLiteRt = true;
      _liteRtExplanation = null;
    });
    var combined = List<FinancialInsight>.from(insights);
    try {
      final advanced = await _advancedData;
      combined.addAll(advanced.insights.map((item) => FinancialInsight(
        id: item.id,
        title: item.title,
        message: item.message,
        severity: item.severity,
        confidence: 0.75,
        evidence: item.evidence,
      )));
    } catch (_) {
      // The base offline analysis remains explainable if the expanded read fails.
    }
    final explanation = await _liteRt.explain(combined);
    if (!mounted) return;
    setState(() {
      _explainingWithLiteRt = false;
      _liteRtExplanation = explanation ??
          'The selected local model could not produce an explanation. Built-in analysis remains available.';
    });
  }

  @override
  void dispose() {
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _askOfflineQuestion(FinancialSnapshot snapshot) async {
    final question = _questionController.text.trim();
    if (question.isEmpty || _answering) return;
    setState(() { _answering = true; _questionAnswer = null; });
    try {
      final advanced = await _advancedData;
      if (!mounted) return;
      final answer = _questionService.answer(question, snapshot, advanced: advanced);
      setState(() => _questionAnswer = answer);
    } catch (_) {
      if (!mounted) return;
      setState(() => _questionAnswer = _questionService.answer(question, snapshot));
    } finally {
      if (mounted) setState(() => _answering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Financial Advisor'),
        actions: [
          IconButton(
            tooltip: 'Refresh analysis',
            onPressed: () {
              setState(_refresh);
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<FinancialSnapshot>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text('Preparing your financial picture…'),
                ],
              ),
            );
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.insights_outlined, size: 42),
                    const SizedBox(height: 12),
                    const Text(
                      'Financial analysis is temporarily unavailable.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _refreshData,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            );
          }

          final data = snapshot.data!;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: RefreshIndicator(
                onRefresh: _refreshData,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Your financial figures are calculated on this device. '
                    'Gemini Nano, when supported, can explain the findings. '
                    'No cloud AI service is used.',
                  ),
                ),
              ),
              if (data.monthsWithData == 0)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 12),
                        const Expanded(child: Text('Your financial picture is not ready yet. Add or import a few transactions to unlock spending trends, recurring patterns and meaningful comparisons. Estimates will remain limited until enough history is available.')),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              FutureBuilder<String>(
                future: _modelStatus,
                builder: (context, model) {
                  final status = model.data ?? 'checking';
                  final label = switch (status) {
                    'available' => 'Gemini Nano is available on this device.',
                    'unsupported_android_version' =>
                      'Gemini Nano requires Android 14+ and a supported device.',
                    'unsupported_build' =>
                      'Gemini Nano is available in the optional Gemini APK. The API 24 core build uses built-in and LiteRT-LM options.',
                    'downloadable' =>
                      'Gemini Nano is supported; its model must be downloaded.',
                    'downloading' => 'Gemini Nano is downloading.',
                    'checking' => 'Checking on-device AI availability…',
                    _ => 'Gemini Nano is unavailable. Built-in analysis is active.',
                  };
                  return Column(
                    children: [
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.memory),
                          title: const Text('On-device language model'),
                          subtitle: Text(label),
                        ),
                      ),
                      if (status == 'downloadable')
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: OutlinedButton.icon(
                            onPressed: _downloading ? null : _download,
                            icon: const Icon(Icons.download),
                            label: Text(
                              _downloading
                                  ? 'Downloading model…'
                                  : 'Download Gemini Nano on this device',
                            ),
                          ),
                        ),
                      if (status == 'available')
                        FilledButton.icon(
                          onPressed: _explaining
                              ? null
                              : () => _explain(data.insights),
                          icon: const Icon(Icons.auto_awesome),
                          label: Text(
                            _explaining
                                ? 'Generating explanation…'
                                : 'Explain insights with Gemini Nano',
                          ),
                        ),
                    ],
                  );
                },
              ),
              FutureBuilder<String>(
                future: _liteRtStatus,
                builder: (context, localModel) {
                  final status = localModel.data ?? 'checking';
                  final label = switch (status) {
                    'ready' => 'A local LiteRT-LM model is installed. Device screening passed; actual model fit is verified at load time.',
                    'model_not_installed' => 'No local language model is installed.',
                    'device_not_eligible' => 'This phone does not meet the conservative memory/storage screening for the selected model.',
                    'unsupported_android_version' => 'LiteRT-LM requires Android 7.0 or later.',
                    'checking' => 'Checking local model availability…',
                    _ => 'Local model runtime is unavailable. Built-in offline analysis remains active.',
                  };
                  return Card(
                    child: ExpansionTile(
                      initiallyExpanded: status == 'ready',
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('Optional local model (advanced)',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Choose a .litertlm model file from a trusted publisher. Models may be hundreds of MB or larger. The app does not download models automatically; the selected file stays on this device.',
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _selectingLiteRtModel ? null : _selectLiteRtModel,
                                    icon: const Icon(Icons.folder_open),
                                    label: Text(_selectingLiteRtModel ? 'Importing model…' : 'Select local model'),
                                  ),
                                  if (status == 'ready')
                                    FilledButton.icon(
                                      onPressed: _explainingWithLiteRt
                                          ? null
                                          : () => _explainWithLiteRt(data.insights),
                                      icon: const Icon(Icons.auto_awesome),
                                      label: Text(_explainingWithLiteRt ? 'Explaining…' : 'Explain with LiteRT-LM'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              if (_liteRtExplanation != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(_liteRtExplanation!),
                  ),
                ),
              if (_explanation != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(_explanation!),
                  ),
                ),
              const SizedBox(height: 12),
              const Text(
                'Recorded financial position',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              _metric('All recorded income', data.incomeCents),
              _metric('All recorded expenses', data.expenseCents),
              _metric('All-record net cash flow', data.netCents),
              _metricText(
                'All-record net-to-income ratio',
                data.savingsRate == null
                    ? null
                    : (data.savingsRate! * 100).toStringAsFixed(1),
                suffix: data.savingsRate == null ? '' : '%',
              ),
              _metric('Active recorded debt', data.outstandingDebtCents),
              _metric('Overdue commitments', data.overdueDuesCents),
              _metric('Due within 30 days', data.upcomingDuesCents),
              const SizedBox(height: 16),
              const Text(
                'Monthly comparison',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              _metric('Current month income (to date)', data.currentMonthIncomeCents),
              _metric('Current month expenses (to date)', data.currentMonthExpenseCents),
              _metric('Previous month income', data.previousMonthIncomeCents),
              _metric('Previous month expenses', data.previousMonthExpenseCents),
              if (data.threeMonthAverageIncomeCents != null &&
                  data.threeMonthAverageExpenseCents != null) ...[
                const SizedBox(height: 8),
                const Text(
                  'Three-month run-rate (estimate, not a guaranteed forecast)',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                _metric(
                  'Average monthly income',
                  data.threeMonthAverageIncomeCents!,
                ),
                _metric(
                  'Average monthly expenses',
                  data.threeMonthAverageExpenseCents!,
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Ask the built-in offline Advisor',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const Text(
                'Available on Android 11 and unsupported Gemini Nano devices. '
                'This uses local rules and recorded figures, not a generative language model.',
              ),
              TextField(
                controller: _questionController,
                textInputAction: TextInputAction.send,
                minLines: 1,
                maxLines: 2,
                maxLength: 160,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _askOfflineQuestion(data),
                decoration: const InputDecoration(
                  hintText: 'e.g. How much did I spend this month?',
                  helperText: 'Your question is processed on this device.',
                  prefixIcon: Icon(Icons.chat_bubble_outline),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _answering || _questionController.text.trim().isEmpty ? null : () => _askOfflineQuestion(data),
                  icon: _answering ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
                  label: Text(_answering ? 'Preparing answer…' : 'Ask offline Advisor'),
                ),
              ),
              if (_questionAnswer != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [Icon(Icons.lightbulb_outline, color: Theme.of(context).colorScheme.primary), const SizedBox(width: 8), const Text('Offline Advisor response', style: TextStyle(fontWeight: FontWeight.bold))]),
                        const SizedBox(height: 8),
                        Text(_questionAnswer!),
                      ],
                    ),
                  ),
                ),
              if (data.debtPriorities.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text(
                  'Debt priority by confirmed interest rate',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const Text(
                  'Highest-rate-first ordering only. This is not a repayment schedule and does not assume an extra payment amount.',
                ),
                for (final debt in data.debtPriorities)
                  Card(
                    child: ListTile(
                      title: Text(debt.accountType),
                      subtitle: Text(
                        'Confirmed rate: ${(debt.interestRateBps / 100).toStringAsFixed(2)}%',
                      ),
                      trailing: Text(_money(debt.outstandingCents)),
                    ),
                  ),
              ],
              if (data.recurringExpenses.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text(
                  'Possible recurring expenses',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const Text(
                  'These are pattern matches, not confirmed subscriptions. Review each one.',
                ),
                for (final candidate in data.recurringExpenses)
                  Card(
                    child: ListTile(
                      title: Text(candidate.category),
                      subtitle: Text(
                        '${candidate.occurrences} similar transactions · '
                        'about every ${candidate.averageIntervalDays} days',
                      ),
                      trailing: Text(_money(candidate.averageAmountCents)),
                    ),
                  ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Evidence-backed insights',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              if (data.insights.isEmpty)
                const Card(child: Padding(padding: EdgeInsets.all(14), child: Text('No actionable insight is available from the current records. Add more history or check again after your next update.'))),
              for (final insight in data.insights)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          insight.title,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        Text(insight.message),
                        const SizedBox(height: 4),
                        Text(
                          'Calculated from recorded data. Review the underlying records before making a financial decision.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          'Confidence ${(insight.confidence * 100).toStringAsFixed(0)}%',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(Icons.fact_check_outlined, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 8),
                        const Text('Data coverage and limitations', style: TextStyle(fontWeight: FontWeight.bold)),
                      ]),
                      const SizedBox(height: 6),
                      Text(
                        '${data.monthsWithData} months contain valid records. '
                        '${data.invalidDateCount} active records with invalid dates were excluded. '
                        'Deleted and future-dated transactions are excluded. '
                        'Figures reflect entered or imported records, not a verified bank balance or complete net worth.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              _advancedIntelligence(),
                ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _metric(String label, int cents) => Card(
        margin: const EdgeInsets.only(bottom: 6),
        child: ListTile(
          minVerticalPadding: 10,
          title: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(_money(cents), textAlign: TextAlign.end, softWrap: true,
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
      );

  Widget _metricText(String label, String? value, {String suffix = ''}) => Card(
        margin: const EdgeInsets.only(bottom: 6),
        child: ListTile(
          minVerticalPadding: 10,
          title: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: Text(value == null ? 'Unavailable' : value + suffix,
                textAlign: TextAlign.end, softWrap: true,
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
      );
}
