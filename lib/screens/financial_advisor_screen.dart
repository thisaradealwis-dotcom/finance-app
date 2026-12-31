import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai/financial_intelligence.dart';
import '../ai/financial_intelligence_v2.dart';
import '../ai/financial_question_service.dart';
import '../entry.dart';
import '../store.dart';

class FinancialAdvisorScreen extends StatefulWidget {
  const FinancialAdvisorScreen({super.key, required this.store});

  final Store store;

  @override
  State<FinancialAdvisorScreen> createState() => _FinancialAdvisorScreenState();
}

class _FinancialAdvisorScreenState extends State<FinancialAdvisorScreen> {
  late Future<_AdvisorData> _data;
  final _question = TextEditingController();
  String? _answer;
  static const MethodChannel _aiChannel = MethodChannel('finance/advisor_ai');
  Map<String, dynamic> _aiStatus = {};
  bool _aiBusy = false;

  @override
  void initState() {
    super.initState();
    _data = _load();
    _refreshAiStatus();
  }

  Future<_AdvisorData> _load() async {
    final entries = await widget.store.all();
    final dues = await widget.store.unpaidDues();
    final accounts = await widget.store.financialAccounts();
    final links = await widget.store.links();
    final asOf = DateTime.now();
    return _AdvisorData(
      basic: const FinancialIntelligenceEngine().analyse(
        entries: entries,
        dues: dues,
        accounts: accounts,
        asOf: asOf,
      ),
      advanced: const FinancialIntelligenceV2Engine().analyse(
        entries: entries,
        links: links,
        accounts: accounts,
        asOf: asOf,
      ),
    );
  }

  Future<void> _refreshAiStatus() async {
    try {
      final values = await Future.wait([
        _aiChannel.invokeMapMethod<String, dynamic>('geminiStatus'),
        _aiChannel.invokeMapMethod<String, dynamic>('liteRtStatus'),
      ]);
      if (!mounted) return;
      setState(() {
        _aiStatus = {
          'gemini': values[0] ?? <String, dynamic>{'status': 'unknown'},
          'liteRt': values[1] ?? <String, dynamic>{'status': 'unknown'},
        };
      });
    } catch (_) {
      if (mounted) setState(() => _aiStatus = {});
    }
  }

  Future<void> _downloadGemini() async {
    setState(() => _aiBusy = true);
    try {
      await _aiChannel.invokeMethod<dynamic>('geminiDownload');
    } catch (_) {
      // The deterministic Advisor remains available if AICore is unavailable.
    } finally {
      if (mounted) {
        setState(() => _aiBusy = false);
        await _refreshAiStatus();
      }
    }
  }

  Future<void> _pickLiteRtModel() async {
    setState(() => _aiBusy = true);
    try {
      await _aiChannel.invokeMethod<dynamic>('pickLiteRtModel');
    } catch (_) {
      // A missing model never blocks the rule-based Advisor.
    } finally {
      if (mounted) {
        setState(() => _aiBusy = false);
        await _refreshAiStatus();
      }
    }
  }

  Future<void> _ask(_AdvisorData data) async {
    final originalQuestion = _question.text.trim();
    if (originalQuestion.isEmpty || _aiBusy) return;
    setState(() {
      _aiBusy = true;
      _answer = 'Understanding your question on this device…';
    });

    String? intent;
    String? backend;
    final prompt = _intentPrompt(originalQuestion);
    try {
      final gemini = _aiStatus['gemini'] as Map<String, dynamic>? ?? {};
      final liteRt = _aiStatus['liteRt'] as Map<String, dynamic>? ?? {};
      String? response;
      if (gemini['available'] == true) {
        try {
          response = await _aiChannel.invokeMethod<String>(
            'geminiGenerate',
            {'prompt': prompt},
          );
          intent = _extractIntent(response ?? '');
          if (intent != null) backend = 'Gemini Nano';
        } catch (_) {
          // Try the imported local model before falling back to rules.
        }
      }
      if (intent == null && liteRt['available'] == true) {
        try {
          response = await _aiChannel.invokeMethod<String>(
            'liteRtGenerate',
            {'prompt': prompt},
          );
          intent = _extractIntent(response ?? '');
          if (intent != null) backend = 'LiteRT-LM';
        } catch (_) {
          // The deterministic parser remains the final fallback.
        }
      }
    } catch (_) {
      // Fall back to the local deterministic parser if an on-device model fails.
    }

    final routedQuestion = _questionForIntent(intent, originalQuestion);
    final answer = const FinancialQuestionService().answer(
      routedQuestion,
      data.basic,
      advanced: data.advanced,
    );
    if (!mounted) return;
    setState(() {
      _answer = backend == null
          ? answer
          : '$answer\n\nQuestion intent interpreted locally by $backend. Financial calculations remain deterministic.';
      _aiBusy = false;
    });
  }

  String _intentPrompt(String question) => '''
Classify the user's question for a private personal-finance app.
Do not answer it and do not calculate any financial values.
Return exactly one JSON object with one key named "intent".
Allowed values: overdue, upcoming_bills, transfers, recurring, unusual, debt,
forecast, spending_trend, last_month, this_month, category_spending,
largest_category, income, expenses, cashflow, unknown.
Use unknown if the question is ambiguous or outside these intents.
Question: ${question.substring(0, question.length > 500 ? 500 : question.length)}
''';

  String? _extractIntent(String response) {
    const allowed = {
      'overdue', 'upcoming_bills', 'transfers', 'recurring', 'unusual',
      'debt', 'forecast', 'spending_trend', 'last_month', 'this_month',
      'category_spending', 'largest_category', 'income', 'expenses',
      'cashflow', 'unknown',
    };
    final match = RegExp(r'"intent"\s*:\s*"([a-z_]+)"', caseSensitive: false)
        .firstMatch(response);
    final value = match?.group(1)?.toLowerCase();
    return value != null && allowed.contains(value) ? value : null;
  }

  String _questionForIntent(String? intent, String original) => switch (intent) {
        'overdue' => 'overdue',
        'upcoming_bills' => 'upcoming bills',
        'transfers' => 'transfers',
        'recurring' => 'recurring payments',
        'unusual' => 'unusual transactions',
        'debt' => 'debt',
        'forecast' => 'forecast',
        'spending_trend' => 'spending trend',
        'last_month' => 'last month',
        'this_month' => 'this month',
        'largest_category' => 'largest category',
        'income' => 'income',
        'expenses' => 'expenses',
        'cashflow' => 'cash flow',
        'category_spending' => original,
        _ => original,
      };

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Financial Advisor'),
          actions: [
            IconButton(
              tooltip: 'Refresh analysis',
              onPressed: () => setState(() {
                _data = _load();
                _answer = null;
              }),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: FutureBuilder<_AdvisorData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Your financial analysis could not be loaded. Refresh and try again.'),
                ),
              );
            }
            final data = snapshot.data!;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.phonelink_lock_outlined),
                    title: Text('Private, on-device analysis'),
                    subtitle: Text('Gemini Nano or an imported LiteRT-LM model may interpret the question on this phone. Only the question text is sent to the local model; financial calculations use the local ledger and deterministic rules. No cloud AI is used.'),
                  ),
                ),
                _aiAvailabilityCard(),
                _summary(data.basic),
                const SizedBox(height: 16),
                _sectionTitle('Key observations'),
                if (data.basic.insights.isEmpty)
                  const Text('Add more records to generate evidence-based observations.')
                else
                  for (final insight in data.basic.insights)
                    _insightCard(insight.title, insight.message, insight.severity),
                const SizedBox(height: 16),
                _sectionTitle('Recurring payments'),
                Text(
                  'Estimated recurring payments due in the next 30 days: LKR ${formatCents(data.advanced.expectedRecurringPaymentsNext30DaysCents)} '
                  '(${data.advanced.expectedRecurringPaymentsNext30DaysCount} candidates).',
                ),
                if (data.advanced.recurringPayments.isEmpty)
                  const Text('No likely recurring payment pattern has been identified yet.')
                else
                  for (final item in data.advanced.recurringPayments)
                    _simpleCard(
                      item.merchant.isEmpty ? item.category : item.merchant,
                      '${item.cadence.name} · ${item.occurrences} observations · typical LKR ${formatCents(item.typicalAmountCents)}',
                    ),
                const SizedBox(height: 16),
                _sectionTitle('Spending trends'),
                if (data.advanced.spendingTrends.isEmpty)
                  const Text('More monthly records are needed to compare spending trends.')
                else
                  for (final trend in data.advanced.spendingTrends)
                    _simpleCard(
                      trend.category,
                      'This month so far: LKR ${formatCents(trend.currentMonthToDateCents)} · previous month to date: LKR ${formatCents(trend.previousMonthToDateCents)}'
                      '${trend.aboveRecentAverage ? ' · above recent average' : ''}',
                    ),
                const SizedBox(height: 16),
                _sectionTitle('Unusual transactions to review'),
                if (data.advanced.unusualExpenses.isEmpty)
                  const Text('No unusually large transactions were identified from the available records.')
                else
                  for (final item in data.advanced.unusualExpenses)
                    _simpleCard(
                      item.merchant.isEmpty ? item.category : item.merchant,
                      '${item.date.toIso8601String().substring(0, 10)} · LKR ${formatCents(item.amountCents)} · ${item.multipleOfMedian.toStringAsFixed(1)}× category median',
                    ),
                const SizedBox(height: 16),
                _sectionTitle('Debt overview'),
                _simpleCard(
                  'Outstanding debt',
                  'LKR ${formatCents(data.advanced.debt.totalOutstandingCents)}',
                ),
                _simpleCard(
                  'Estimated monthly interest',
                  data.advanced.debt.estimatedMonthlyInterestCents == 0
                      ? 'LKR 0'
                      : 'LKR ${formatCents(data.advanced.debt.estimatedMonthlyInterestCents)}',
                ),
                if (data.advanced.debt.accountsMissingInterestRate > 0)
                  Text(
                    '${data.advanced.debt.accountsMissingInterestRate} account(s) have no confirmed interest rate. Add the correct rates before relying on payoff estimates.',
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                const SizedBox(height: 16),
                _sectionTitle('Ask about your records'),
                const Text('The on-device model only identifies the question type. Exact amounts and comparisons are calculated from your local records.'),
                TextField(
                  controller: _question,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _ask(data),
                  decoration: InputDecoration(
                    hintText: 'e.g. How much did I spend last month?',
                    suffixIcon: IconButton(
                      onPressed: () => _ask(data),
                      icon: const Icon(Icons.send),
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_aiBusy) const LinearProgressIndicator(),
                if (_answer != null) ...[
                  const SizedBox(height: 10),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(_answer!),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                const Text(
                  'These are estimates based on the records you entered or imported. They are not bank-confirmed balances or guaranteed forecasts. Review every candidate before acting.',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
              ],
            );
          },
        ),
      );

  Widget _aiAvailabilityCard() {
    final gemini = _aiStatus['gemini'] as Map<String, dynamic>? ?? {};
    final liteRt = _aiStatus['liteRt'] as Map<String, dynamic>? ?? {};
    final geminiStatus = gemini['status']?.toString() ?? 'checking';
    final liteRtStatus = liteRt['status']?.toString() ?? 'checking';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('On-device AI engines', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('Gemini Nano: $geminiStatus'),
            Text('LiteRT-LM: $liteRtStatus'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (geminiStatus == 'downloadable')
                  OutlinedButton(
                    onPressed: _aiBusy ? null : _downloadGemini,
                    child: const Text('Download Gemini Nano'),
                  ),
                OutlinedButton(
                  onPressed: _aiBusy ? null : _pickLiteRtModel,
                  child: const Text('Import LiteRT-LM model'),
                ),
                IconButton(
                  tooltip: 'Refresh AI availability',
                  onPressed: _aiBusy ? null : _refreshAiStatus,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const Text(
              'Gemini Nano depends on device support. LiteRT-LM requires a compatible .litertlm model file. If neither is available, the deterministic Advisor still works.',
              style: TextStyle(fontSize: 12, color: Colors.blueGrey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summary(FinancialSnapshot data) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Your recorded cash flow', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              _metric('Income', data.incomeCents),
              _metric('Expenses', data.expenseCents),
              _metric('Net recorded cash flow', data.netCents),
              Text(
                'Savings ratio: ${data.savingsRate == null ? 'not available' : '${(data.savingsRate! * 100).toStringAsFixed(1)}%'}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text('Upcoming commitments: LKR ${formatCents(data.upcomingDuesCents)} · overdue: LKR ${formatCents(data.overdueDuesCents)}'),
            ],
          ),
        ),
      );

  Widget _metric(String label, int cents) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label),
            Text('LKR ${formatCents(cents)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      );

  Widget _insightCard(String title, String message, String severity) => Card(
        child: ListTile(
          leading: Icon(
            severity == 'high' ? Icons.warning_amber_rounded : Icons.lightbulb_outline,
            color: severity == 'high' ? Colors.deepOrange : null,
          ),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(message),
        ),
      );

  Widget _simpleCard(String title, String detail) => Card(
        child: ListTile(
          dense: true,
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(detail),
        ),
      );
}

class _AdvisorData {
  const _AdvisorData({required this.basic, required this.advanced});
  final FinancialSnapshot basic;
  final FinancialIntelligenceV2Snapshot advanced;
}
