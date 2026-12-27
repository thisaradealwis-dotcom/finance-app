import 'package:flutter/material.dart';

import '../entry.dart';
import '../store.dart';

class BudgetPlannerScreen extends StatefulWidget {
  const BudgetPlannerScreen({super.key, required this.store});
  final Store store;

  @override
  State<BudgetPlannerScreen> createState() => _BudgetPlannerScreenState();
}

class _BudgetPlannerScreenState extends State<BudgetPlannerScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  Map<String, int> _plan = {};
  List<Entry> _entries = [];
  List<Map<String, Object?>> _accounts = [];
  List<Map<String, Object?>> _recurring = [];
  bool _loading = true;
  String? _error;

  String get _monthKey => formatDate(_month).substring(0, 7);
  String get _monthLabel => '${_month.year} · ${_month.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final results = await Future.wait([
        widget.store.monthlyBudgets(_monthKey),
        widget.store.month(_monthKey),
        widget.store.financialAccounts(),
        widget.store.recurringBills(),
      ]);
      if (!mounted) return;
      setState(() {
        _plan = results[0] as Map<String, int>;
        _entries = results[1] as List<Entry>;
        _accounts = results[2] as List<Map<String, Object?>>;
        _recurring = results[3] as List<Map<String, Object?>>;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  void _moveMonth(int amount) {
    setState(() => _month = DateTime(_month.year, _month.month + amount));
    _load();
  }

  int get _incomeTarget => _plan['__income_target__'] ?? 0;
  int get _budgetTotal => _plan.entries
      .where((e) => e.key != '__income_target__')
      .fold(0, (sum, e) => sum + e.value);
  int get _actualIncome => _entries.where((e) => e.isIncome)
      .fold(0, (sum, e) => sum + e.amountCents);
  int get _actualExpenses => _entries.where((e) => !e.isIncome)
      .fold(0, (sum, e) => sum + e.amountCents);
  int get _plannedSurplus => _incomeTarget - _budgetTotal;
  int get _commitments => _accounts.fold(0, (sum, row) =>
      sum + ((row['monthly_payment_cents'] as int?) ?? 0)) +
      _recurring.fold(0, (sum, row) => sum + (row['amount_cents'] as int));

  Map<String, int> get _actualByCategory {
    final values = <String, int>{};
    for (final entry in _entries.where((e) => !e.isIncome)) {
      values[entry.category] = (values[entry.category] ?? 0) + entry.amountCents;
    }
    return values;
  }

  Future<void> _editIncomeTarget() async {
    final value = await _amountDialog('Expected monthly income', _incomeTarget);
    if (value == null) return;
    await widget.store.saveMonthlyIncomeTarget(month: _monthKey, amountCents: value);
    await _load();
  }

  Future<int?> _amountDialog(String title, int current) async {
    final controller = TextEditingController(
      text: current == 0 ? '' : (current / 100).toStringAsFixed(2));
    final result = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Amount (LKR)', hintText: '25000.00'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final amount = parseCents(controller.text);
              if (amount == null || amount <= 0) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('Enter a valid amount greater than zero.')));
                return;
              }
              Navigator.pop(dialogContext, amount);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _addBudget([String? existing]) async {
    final categoryController = TextEditingController(text: existing ?? '');
    final amountController = TextEditingController(
      text: existing == null || _plan[existing] == null
          ? '' : (_plan[existing]! / 100).toStringAsFixed(2));
    final categories = <String>{
      ...expenseCategories,
      ..._plan.keys.where((key) => key != '__income_target__'),
    }.toList()..sort();
    String selected = existing ?? categories.first;
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text(existing == null ? 'Add category budget' : 'Edit category budget'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: selected,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Expense category'),
              items: categories.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) { if (v != null) refresh(() => selected = v); },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Monthly limit (LKR)'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final amount = parseCents(amountController.text);
                if (amount == null || amount <= 0) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    const SnackBar(content: Text('Enter a valid limit greater than zero.')));
                  return;
                }
                Navigator.pop(dialogContext, {'category': selected, 'amount': amount});
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    categoryController.dispose();
    amountController.dispose();
    if (result == null) return;
    await widget.store.saveMonthlyBudget(
      month: _monthKey,
      category: result['category'] as String,
      amountCents: result['amount'] as int);
    await _load();
  }

  Future<void> _deleteBudget(String category) async {
    await widget.store.deleteMonthlyBudget(_monthKey, category);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final actual = _actualByCategory;
    final budgets = _plan.entries.where((e) => e.key != '__income_target__').toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return Scaffold(
      appBar: AppBar(title: const Text('Monthly budget & plan')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addBudget,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add budget'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Could not load plan: $_error')))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                    children: [
                      Row(children: [
                        IconButton(onPressed: () => _moveMonth(-1), icon: const Icon(Icons.chevron_left)),
                        Expanded(child: Text(_monthLabel, textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
                        IconButton(onPressed: () => _moveMonth(1), icon: const Icon(Icons.chevron_right)),
                      ]),
                      const SizedBox(height: 8),
                      Card(child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('EXPECTED MONTHLY INCOME', style: TextStyle(fontSize: 11, letterSpacing: 1, fontWeight: FontWeight.w800, color: Color(0xFF758398))),
                          const SizedBox(height: 6),
                          Row(children: [
                            Expanded(child: Text(_incomeTarget == 0 ? 'Not set' : 'LKR ${formatCents(_incomeTarget)}',
                              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800))),
                            TextButton(onPressed: _editIncomeTarget, child: Text(_incomeTarget == 0 ? 'Set target' : 'Edit')),
                          ]),
                          const Divider(height: 22),
                          _metric('Actual income recorded', _actualIncome),
                          _metric('Actual expenses recorded', _actualExpenses),
                          _metric('Total category limits', _budgetTotal),
                          const Divider(height: 22),
                          _metric('Planned month-end surplus', _plannedSurplus,
                            color: _plannedSurplus < 0 ? const Color(0xFFC45151) : const Color(0xFF16845B)),
                          if (_incomeTarget > 0 && _budgetTotal > _incomeTarget)
                            const Padding(padding: EdgeInsets.only(top: 8), child: Text(
                              'Warning: your planned category limits exceed your expected income.',
                              style: TextStyle(color: Color(0xFFC45151), fontWeight: FontWeight.w700, fontSize: 12))),
                        ]),
                      )),
                      const SizedBox(height: 16),
                      const Text('Category spending limits', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      if (budgets.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('No category budgets yet. Add limits for the categories where you want to control spending.')))
                      else
                        for (final item in budgets)
                          _budgetCard(item.key, item.value, actual[item.key] ?? 0),
                      const SizedBox(height: 16),
                      const Text('Commitments reference', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
                        _metric('Recorded monthly loan/card payments', _accounts.fold(0, (sum, row) => sum + ((row['monthly_payment_cents'] as int?) ?? 0))),
                        _metric('Recurring bill amounts', _recurring.fold(0, (sum, row) => sum + (row['amount_cents'] as int))),
                        const SizedBox(height: 6),
                        const Text('Reference only. Check whether these commitments are already included in your category budgets to avoid counting them twice.',
                          style: TextStyle(color: Color(0xFF758398), fontSize: 11, height: 1.4)),
                      ]))),
                      const SizedBox(height: 16),
                      const Text('Forecast notes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(
                        _incomeTarget == 0
                            ? 'Set an income target and category limits to calculate a planned surplus. This is a plan, not a bank-balance forecast.'
                            : 'The planned surplus is expected income minus your category limits. Actual income and expenses are shown separately and are based only on records entered for this month.',
                        style: const TextStyle(height: 1.45, color: Color(0xFF526176))))),
                    ],
                  ),
                ),
    );
  }

  Widget _metric(String label, int cents, {Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [
      Expanded(child: Text(label, style: const TextStyle(color: Color(0xFF758398), fontSize: 12))),
      Text('LKR ${formatCents(cents)}', style: TextStyle(fontWeight: FontWeight.w800, color: color)),
    ]),
  );

  Widget _budgetCard(String category, int limit, int spent) {
    final remaining = limit - spent;
    final progress = (spent / limit).clamp(0.0, 1.0);
    final exceeded = spent > limit;
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(category, style: const TextStyle(fontWeight: FontWeight.w800))),
            PopupMenuButton<String>(
              onSelected: (v) => v == 'edit' ? _addBudget(category) : _deleteBudget(category),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(child: Text('Spent: LKR ${formatCents(spent)}', style: const TextStyle(fontSize: 12, color: Color(0xFF758398)))),
            Text('Limit: LKR ${formatCents(limit)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 8),
          ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(
            value: progress, minHeight: 8,
            color: exceeded ? const Color(0xFFC45151) : null)),
          const SizedBox(height: 5),
          Text(exceeded ? 'Over budget by LKR ${formatCents(-remaining)}' : 'Remaining: LKR ${formatCents(remaining)}',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
              color: exceeded ? const Color(0xFFC45151) : const Color(0xFF16845B))),
        ]),
      ),
    );
  }
}
