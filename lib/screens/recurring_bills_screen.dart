import 'package:flutter/material.dart';

import '../entry.dart';
import '../store.dart';

class RecurringBillsScreen extends StatefulWidget {
  const RecurringBillsScreen({super.key, required this.store});
  final Store store;

  @override
  State<RecurringBillsScreen> createState() => _RecurringBillsScreenState();
}

class _RecurringBillsScreenState extends State<RecurringBillsScreen> {
  List<Map<String, Object?>> _bills = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // Generate the next 90 days of due records; generation is idempotent.
      await widget.store.generateRecurringDues();
      final rows = await widget.store.recurringBills();
      if (mounted) setState(() { _bills = rows; _loading = false; });
    } catch (error) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load recurring bills: $error')),
        );
      }
    }
  }

  Future<void> _add() async {
    final bill = await showDialog<Map<String, Object?>>(
      context: context, builder: (_) => const _RecurringBillDialog());
    if (bill == null) return;
    try {
      await widget.store.saveRecurringBill(bill);
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save recurring bill: $error')),
      );
    }
  }

  Future<void> _archive(String id) async {
    await widget.store.archiveRecurringBill(id);
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recurring bills')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _loading ? null : _add,
      icon: const Icon(Icons.add),
      label: const Text('Add recurring bill'),
    ),
    body: _loading ? const Center(child: CircularProgressIndicator()) :
      _bills.isEmpty ? const Center(child: Text('No recurring bills configured.')) :
      ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        itemCount: _bills.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final bill = _bills[index];
          return Card(child: ListTile(
            leading: const Icon(Icons.event_repeat),
            title: Text(bill['title'] as String),
            subtitle: Text('LKR ${formatCents(bill['amount_cents'] as int)} • '
              'Next due ${bill['next_due_date']} • Day ${bill['due_day']}'),
            trailing: PopupMenuButton<String>(
              onSelected: (value) { if (value == 'archive') _archive(bill['id'] as String); },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'archive', child: Text('Stop recurring bill')),
              ],
            ),
          ));
        },
      ),
  );
}

class _RecurringBillDialog extends StatefulWidget {
  const _RecurringBillDialog();

  @override
  State<_RecurringBillDialog> createState() => _RecurringBillDialogState();
}

class _RecurringBillDialogState extends State<_RecurringBillDialog> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  final _minimum = TextEditingController();
  final _day = TextEditingController(text: DateTime.now().day.toString());
  DateTime _firstDue = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _minimum.dispose();
    _day.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context, initialDate: _firstDue,
      firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (picked != null && mounted) setState(() => _firstDue = picked);
  }

  void _save() {
    final amount = parseCents(_amount.text);
    final minimumText = _minimum.text.trim();
    final minimum = minimumText.isEmpty ? null : parseCents(minimumText);
    final day = int.tryParse(_day.text);
    if (_title.text.trim().isEmpty || _title.text.trim().length > 120 ||
        amount == null || amount <= 0 || day == null || day < 1 || day > 31 ||
        (minimumText.isNotEmpty && (minimum == null || minimum < 0 || minimum > amount))) {
      setState(() => _error = 'Enter a name, valid amount, due day (1–31) and valid minimum.');
      return;
    }
    Navigator.pop(context, {
      'id': newId(), 'title': _title.text.trim(), 'amount_cents': amount,
      'due_day': day, 'minimum_cents': minimum,
      'next_due_date': formatDate(_firstDue), 'active': 1,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add recurring bill'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _title, textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Bill name')),
      TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Amount (LKR)')),
      TextField(controller: _minimum, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Minimum payment (optional)')),
      TextField(controller: _day, keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Monthly due day (1–31)')),
      ListTile(contentPadding: EdgeInsets.zero, title: Text('First due date: ${formatDate(_firstDue)}'),
        trailing: const Icon(Icons.calendar_month), onTap: _pickDate),
      if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
