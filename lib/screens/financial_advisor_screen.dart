import 'package:flutter/material.dart';

import '../due.dart';
import '../entry.dart';
import '../store.dart';
import '../ai/financial_intelligence.dart';

class FinancialAdvisorScreen extends StatelessWidget {
  const FinancialAdvisorScreen({super.key, required this.store});
  final Store store;

  Future<FinancialSnapshot> _load() async {
    final values = await Future.wait([
      store.all(),
      store.unpaidDues(),
      store.financialAccounts(),
    ]);
    return const FinancialIntelligenceEngine().analyse(
      entries: values[0] as List<Entry>,
      dues: values[1] as List<Due>,
      accounts: values[2] as List<Map<String, Object?>>,
      asOf: DateTime.now(),
    );
  }

  String _money(int cents) => 'LKR ${formatCents(cents)}';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AI Financial Advisor')),
    body: FutureBuilder<FinancialSnapshot>(
      future: _load(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return const Center(child: Text('Financial analysis is temporarily unavailable.'));
        }
        final s = snapshot.data!;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Private, on-device financial insights',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  SizedBox(height: 6),
                  Text('Your financial records are analysed locally. No cloud AI is used. The current advisor uses transparent financial rules; a compatible language model is an optional future layer.'),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            const Text('Your recorded position', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            _metric('Income recorded', _money(s.incomeCents)),
            _metric('Expenses recorded', _money(s.expenseCents)),
            _metric('Net recorded cash flow', _money(s.netCents)),
            _metric('Savings rate', s.savingsRate == null ? 'Not available' : '${(s.savingsRate! * 100).toStringAsFixed(1)}%'),
            _metric('Outstanding recorded debt', _money(s.outstandingDebtCents)),
            _metric('Overdue commitments', _money(s.overdueDuesCents)),
            _metric('Due in next 30 days', _money(s.upcomingDuesCents)),
            const SizedBox(height: 16),
            const Text('Insights and recommended reviews', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            for (final insight in s.insights)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(insight.title, style: const TextStyle(fontWeight: FontWeight.w800))),
                      Text(insight.severity.toUpperCase(),
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
                          color: insight.severity == 'high' ? Colors.red : Theme.of(context).colorScheme.primary)),
                    ]),
                    const SizedBox(height: 6),
                    Text(insight.message),
                    if (insight.evidence.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text('Evidence: ${insight.evidence.entries.map((e) => '${e.key}: ${e.value}').join(' · ')}',
                        style: Theme.of(context).textTheme.bodySmall),
                    ],
                    const SizedBox(height: 4),
                    Text('Confidence: ${(insight.confidence * 100).toStringAsFixed(0)}%',
                      style: Theme.of(context).textTheme.labelSmall),
                  ]),
                ),
              ),
            const SizedBox(height: 12),
            Text('Coverage: ${s.monthsWithData} months contain records. This analysis excludes deleted transactions and only reflects information entered or imported into this app. It is not a verified bank balance, full net worth calculation or regulated financial advice.',
              style: Theme.of(context).textTheme.bodySmall),
          ],
        );
      },
    ),
  );

  Widget _metric(String label, String value) => Card(
    child: ListTile(
      dense: true,
      title: Text(label),
      trailing: Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
    ),
  );
}
