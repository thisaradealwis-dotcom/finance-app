import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/interaction.dart';

import '../ai/advisor_ai_service.dart';
import '../ai/financial_intelligence.dart';
import '../ai/financial_intelligence_v2.dart';
import '../ai/financial_question_service.dart' show FinancialQuestionService;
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
  _AdvisorData? _cachedData;
  final _question = TextEditingController();
  String? _answer;
  String? _lastQuestion;
  final _advisorAi = const AdvisorAiService();
  AdvisorModelProvider _selectedModelProvider = AdvisorModelProvider.geminiNano;
  Map<String, dynamic> _aiStatus = {};
  bool _aiBusy = false;
  bool _geminiTelemetryAcknowledged = false;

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
    final result = _AdvisorData(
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
    _cachedData = result;
    return result;
  }

  Future<void> _refreshAiStatus() async {
    try {
      // LiteRT-LM is fully local. Do not even query AICore until the user
      // acknowledges ML Kit's diagnostics/usage-metrics disclosure.
      final liteRt = await _advisorAi.checkStatus(AdvisorModelProvider.liteRtLm);
      final gemini = _geminiTelemetryAcknowledged
          ? await _advisorAi.checkStatus(AdvisorModelProvider.geminiNano)
          : const AdvisorModelAvailability(
              status: 'consent_required',
              available: false,
            );
      if (!mounted) return;
      setState(() {
        _aiStatus = {
          'gemini': {'status': gemini.status, 'available': gemini.available},
          'liteRt': {
            'status': liteRt.status,
            'available': liteRt.available,
            'modelBytes': liteRt.modelBytes,
          },
        };
      });
    } catch (_) {
      if (mounted) setState(() => _aiStatus = {});
    }
  }

  Future<void> _downloadGemini() async {
    if (!_geminiTelemetryAcknowledged) return;
    setState(() => _aiBusy = true);
    try {
      await _advisorAi.downloadGeminiNano();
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
      final imported = await _advisorAi.importLiteRtModel();
      if (mounted && imported != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('LiteRT-LM model imported and passed its local inference check.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('LiteRT-LM model import failed: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _aiBusy = false);
        await _refreshAiStatus();
      }
    }
  }

  Future<void> _ask(_AdvisorData data) async {
    final question = _question.text.trim();
    if (question.isEmpty || _aiBusy) return;
    final service = const FinancialQuestionService();
    var answer = service.answer(
      question,
      data.basic,
      advanced: data.advanced,
      previousQuestion: _lastQuestion,
    );

    // Prefer fast deterministic understanding. Invoke a local language model
    // only when the rule parser cannot safely identify the user's intent.
    if (answer.startsWith('I could not confidently match')) {
      setState(() {
        _aiBusy = true;
        _answer = 'Interpreting your question on this device…';
      });
      try {
        final gemini = _aiStatus['gemini'] as Map<String, dynamic>? ?? {};
        final liteRt = _aiStatus['liteRt'] as Map<String, dynamic>? ?? {};
        final selectedAvailable = _selectedModelProvider == AdvisorModelProvider.geminiNano
            ? gemini['available'] == true
            : liteRt['available'] == true;
        final fallbackAvailable = _selectedModelProvider == AdvisorModelProvider.geminiNano
            ? liteRt['available'] == true
            : gemini['available'] == true;
        final provider = selectedAvailable
            ? _selectedModelProvider
            : fallbackAvailable
                ? (_selectedModelProvider == AdvisorModelProvider.geminiNano
                    ? AdvisorModelProvider.liteRtLm
                    : AdvisorModelProvider.geminiNano)
                : null;
        if (provider != null) {
          final output = await _advisorAi.classifyQuestion(provider, question);
          final canonical = AdvisorAiService.canonicalQuestion(
            output,
            data.basic.categoryExpenseCents.keys,
          );
          if (canonical != null) {
            answer = service.answer(
              canonical,
              data.basic,
              advanced: data.advanced,
              previousQuestion: _lastQuestion,
            );
            final modelName = provider == AdvisorModelProvider.geminiNano
                ? 'Gemini Nano'
                : 'LiteRT-LM';
            answer = '$answer\n\nQuestion intent interpreted locally by $modelName. Financial calculations remain deterministic.';
          } else {
            answer = '$answer\n\nThe on-device model could not map the question to a supported topic. Try a clearer question or another wording.';
          }
        } else {
          answer = '$answer\n\nNo supported on-device model is ready. The deterministic Advisor remains available for recognised questions.';
        }
      } catch (_) {
        answer = '$answer\n\nThe on-device model is unavailable or failed. The deterministic Advisor remains available.';
      } finally {
        if (mounted) setState(() => _aiBusy = false);
      }
    }

    if (mounted) {
      setState(() {
        _answer = answer;
        if (!answer.startsWith('I could not confidently match')) {
          _lastQuestion = question;
        }
      });
    }
  }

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
              onPressed: () {
                HapticFeedback.lightImpact();
                setState(() {
                  _data = _load();
                  _answer = null;
                });
              },
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: FutureBuilder<_AdvisorData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                snapshot.data == null && _cachedData == null) {
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  FinanceSkeleton(height: 96),
                  SizedBox(height: 12),
                  FinanceSkeleton(height: 140),
                  SizedBox(height: 12),
                  FinanceSkeleton(height: 84),
                  SizedBox(height: 8),
                  FinanceSkeleton(height: 84),
                ],
              );
            }
            if (snapshot.hasError && _cachedData == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Your financial analysis could not be loaded. Your saved records are unchanged.'),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () => setState(() => _data = _load()),
                      child: const Text('Try again'),
                    ),
                  ]),
                ),
              );
            }
            final data = snapshot.data ?? _cachedData;
            if (data == null) return const SizedBox.shrink();
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.phonelink_lock_outlined),
                    title: Text('Private, on-device analysis'),
                    subtitle: Text('The question and model response are processed on this phone; financial records are never added to model prompts. Gemini Nano uses Google AICore and requires a separate diagnostics opt-in. LiteRT-LM runs locally with an imported model. Financial calculations remain deterministic.'),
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
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    ActionChip(
                      label: const Text('Spending this month'),
                      onPressed: _aiBusy ? null : () {
                        HapticFeedback.selectionClick();
                        _question.text = 'How much did I spend this month?';
                        _ask(data);
                      },
                    ),
                    ActionChip(
                      label: const Text('Overdue bills'),
                      onPressed: _aiBusy ? null : () {
                        HapticFeedback.selectionClick();
                        _question.text = 'Which bills are overdue?';
                        _ask(data);
                      },
                    ),
                    ActionChip(
                      label: const Text('Debt overview'),
                      onPressed: _aiBusy ? null : () {
                        HapticFeedback.selectionClick();
                        _question.text = 'How much debt do I have?';
                        _ask(data);
                      },
                    ),
                  ],
                ),
                TextField(
                  controller: _question,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _ask(data),
                  decoration: InputDecoration(
                    hintText: 'e.g. How much did I spend last month?',
                    suffixIcon: IconButton(
                      onPressed: _aiBusy ? null : () => _ask(data),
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
                Text(
                  'These are estimates based on the records you entered or imported. They are not bank-confirmed balances or guaranteed forecasts. Review every candidate before acting.',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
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
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow Gemini Nano on this device'),
              subtitle: const Text(
                'Gemini Nano processes the question locally. ML Kit sends Google diagnostics/usage metrics: device and app details, identifiers, latency, API configuration, input/output size, feature version, event type and error codes. Google says these metrics are encrypted in transit and not shared with third parties. The question and financial records are not sent. AICore may contact Google for model downloads, updates and compatibility information. This feature is subject to Google\'s ML Kit GenAI API Additional Terms, which require the API user/developer to be 18 or older and prohibit use in apps directed to or likely to be accessed by under-18s. The app owner must confirm this adult-only product requirement before release. This session-only choice acknowledges the diagnostics disclosure before the app checks or uses Gemini Nano.',
              ),
              value: _geminiTelemetryAcknowledged,
              onChanged: _aiBusy
                  ? null
                  : (enabled) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _geminiTelemetryAcknowledged = enabled;
                        if (!enabled) {
                          _aiStatus['gemini'] = {
                            'status': 'consent_required',
                            'available': false,
                          };
                        }
                      });
                      _refreshAiStatus();
                    },
            ),
            const SizedBox(height: 6),
            DropdownButtonFormField<AdvisorModelProvider>(
              value: _selectedModelProvider,
              decoration: const InputDecoration(
                labelText: 'Preferred question model',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: AdvisorModelProvider.geminiNano,
                  child: Text('Gemini Nano'),
                ),
                DropdownMenuItem(
                  value: AdvisorModelProvider.liteRtLm,
                  child: Text('LiteRT-LM'),
                ),
              ],
              onChanged: _aiBusy
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() => _selectedModelProvider = value);
                      }
                    },
            ),
            const SizedBox(height: 8),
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
              'Gemini Nano is available only on supported AICore devices and only after the diagnostics opt-in above. LiteRT-LM requires a compatible .litertlm file from a trusted source; the app test-runs it locally before accepting it. Imported models are stored in private app storage. If neither is available, the deterministic Advisor still works.',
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

  Widget _metric(String label, int cents) {
    final scheme = Theme.of(context).colorScheme;
    final amountColor = label == 'Income'
        ? (Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF8FE0B5)
            : const Color(0xFF087A4B))
        : label == 'Expenses'
            ? (Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFFFFB4AB)
                : const Color(0xFFB3261E))
            : cents < 0
                ? scheme.error
                : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label, style: TextStyle(color: scheme.onSurface))),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              'LKR ${formatCents(cents)}',
              textAlign: TextAlign.end,
              style: TextStyle(
                color: amountColor,
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
          ),
        ],
      ),
    );
  }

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
