import 'package:flutter/material.dart';

import '../../core/app_files.dart';
import '../../core/design.dart';
import '../../records/models/entry.dart';
import '../goals/goals.dart';
import '../../core/store.dart';
import '../../debt/screens/financial_accounts_screen.dart';

/// Emergency fund, independence target and net worth, from the user's own
/// savings figure and the records.
class GoalsScreen extends StatefulWidget {
  const GoalsScreen({super.key, required this.store});
  final Store store;

  @override
  State<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends State<GoalsScreen> {
  final _saved = TextEditingController();
  final _monthly = TextEditingController();
  var _months = 6;
  var _times = 25;
  int? _average;
  var _debts = 0;
  var _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _saved.dispose();
    _monthly.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final json = await readAppJson(goalsFile);
    final entries = await widget.store.all();
    final accounts = await widget.store.financialAccounts();
    if (!mounted) return;
    setState(() {
      _saved.text = '${json['saved'] ?? ''}';
      _monthly.text = '${json['monthly'] ?? ''}';
      _months = json['months'] is int ? json['months'] as int : 6;
      _times = json['times'] is int ? json['times'] as int : 25;
      _average = averageMonthlySpending(entries, DateTime.now());
      _debts = accounts.fold(0, (sum, a) => sum + (a['outstanding_cents'] as int));
      _loading = false;
    });
  }

  void _keep() {
    setState(() {});
    writeAppJson(goalsFile, {
      'saved': _saved.text,
      'monthly': _monthly.text,
      'months': _months,
      'times': _times,
    });
  }

  Widget _goal(String title, int have, int target, String note) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Money(target, size: 24),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: progress(have, target), minHeight: 9),
                const SizedBox(height: 8),
                Text('${(progress(have, target) * 100).floor()}% saved. $note',
                    style: TextStyle(color: mutedToneFor(context), height: 1.4)),
              ],
            ),
          ),
        ),
      );

  Widget _choice(String label, int value, List<int> options, String unit, void Function(int) set) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          Wrap(spacing: 8, children: [
            for (final o in options)
              ChoiceChip(
                label: Text('$o $unit'),
                selected: value == o,
                onSelected: (_) {
                  set(o);
                  _keep();
                },
              ),
          ]),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final saved = parseCents(_saved.text) ?? 0;
    // A typed figure wins over the average of the records.
    final monthly = parseCents(_monthly.text) ?? _average;
    return Scaffold(
      appBar: AppBar(title: const Text('Freedom goals')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  controller: _saved,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Savings and investments now (LKR)'),
                  onChanged: (_) => _keep(),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _monthly,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: 'Spending in a normal month (LKR)',
                    hintText: _average == null
                        ? 'Type it: no full month of records yet'
                        : 'From your records: ${formatCents(_average!)}',
                  ),
                  onChanged: (_) => _keep(),
                ),
                const SizedBox(height: 16),
                _choice('Emergency fund covers', _months, const [3, 6, 12], 'months', (v) => _months = v),
                const SizedBox(height: 8),
                _choice('Independence target', _times, const [20, 25, 30], 'years', (v) => _times = v),
                const SizedBox(height: 16),
                if (monthly == null || monthly <= 0)
                  const Text('Enter a normal month of spending to see your targets.')
                else ...[
                  _goal('Emergency fund', saved, emergencyTarget(monthly, _months),
                      '$_months months of spending.'),
                  _goal('Financial independence', saved, independenceTarget(monthly, _times),
                      '$_times years of spending. A rough rule of thumb that ignores inflation and returns.'),
                ],
                Card(
                  child: ListTile(
                    title: const Text('Savings minus debts'),
                    subtitle: Text('LKR ${formatCents(saved)} saved, LKR ${formatCents(_debts)} owed on saved cards and loans'),
                    trailing: Text(
                      '${saved < _debts ? '−' : ''}${formatCents((saved - _debts).abs())}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onTap: () async {
                      await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => FinancialAccountsScreen(store: widget.store)));
                      if (mounted) await _load();
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
