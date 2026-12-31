import 'package:flutter/material.dart';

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

  @override
  void initState() {
    super.initState();
    _data = _load();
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

  void _ask(_AdvisorData data) {
    setState(() {
      _answer = const FinancialQuestionService().answer(
        _question.text,
        data.basic,
        advanced: data.advanced,
      );
    });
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
                    subtitle: Text('Rule-based analysis and statistical patterns run on this phone. No financial records are sent to a cloud AI service; this is not a generative AI chat model.'),
                  ),
                ),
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
