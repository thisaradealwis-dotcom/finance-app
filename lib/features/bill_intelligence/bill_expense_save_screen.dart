import 'package:flutter/material.dart';

import '../../bill_item.dart';
import '../../entry.dart';
import 'bill_capture_screen.dart';

/// Final confirmation step: turns a reviewed OCR draft into one parent
/// expense and verified item rows, saved atomically by the caller.
class BillExpenseSaveScreen extends StatefulWidget {
  const BillExpenseSaveScreen({
    super.key,
    required this.result,
    required this.saveBillExpense,
  });

  final BillIntelligenceResult result;
  final Future<void> Function(Entry entry, List<BillItemRecord> items)
      saveBillExpense;

  @override
  State<BillExpenseSaveScreen> createState() => _BillExpenseSaveScreenState();
}

class _BillExpenseSaveScreenState extends State<BillExpenseSaveScreen> {
  final _noteController = TextEditingController();
  String _category = 'Shopping';
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (selected != null && mounted) setState(() => _date = selected);
  }

  Future<void> _save() async {
    final draft = widget.result.draft;
    if (_saving || !draft.canConfirm) return;

    setState(() => _saving = true);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final entryId = newId();
    final entry = Entry(
      id: entryId,
      isIncome: false,
      amountCents: draft.itemsTotalCents,
      category: _category,
      date: formatDate(_date),
      note: _noteController.text.trim(),
      billFile: widget.result.billFileName,
      updatedAt: timestamp,
    );
    final items = [
      for (final item in draft.items)
        BillItemRecord(
          id: newId(),
          entryId: entryId,
          description: item.description.trim(),
          category: item.category,
          quantity: item.quantity,
          unitPriceCents: item.unitPriceCents,
          amountCents: item.amountCents,
          updatedAt: timestamp,
          verified: true,
          isAdjustment: item.isAdjustment,
        ),
    ];

    try {
      await widget.saveBillExpense(entry, items);
      if (!mounted) return;
      Navigator.of(context).pop(entry);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save this bill expense: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.result.draft;
    return Scaffold(
      appBar: AppBar(title: const Text('Save bill expense')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'The verified items will be saved as one expense with separate '
            'item details. The original bill photo stays attached privately.',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _category,
            decoration: const InputDecoration(labelText: 'Expense category'),
            items: [
              for (final category in expenseCategories)
                DropdownMenuItem(value: category, child: Text(category)),
            ],
            onChanged: _saving
                ? null
                : (value) {
                    if (value != null) setState(() => _category = value);
                  },
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_month_outlined),
            title: const Text('Expense date'),
            subtitle: Text(formatDate(_date)),
            trailing: TextButton(
              onPressed: _saving ? null : _chooseDate,
              child: const Text('Change'),
            ),
          ),
          TextField(
            controller: _noteController,
            enabled: !_saving,
            decoration: const InputDecoration(
              labelText: 'Merchant / note (optional)',
              hintText: 'e.g. Keells, Cargills, local shop',
            ),
          ),
          const SizedBox(height: 18),
          const Text('Verified items',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 8),
          for (final item in draft.items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.description),
              subtitle: Text(
                '${item.isAdjustment ? 'Adjustment' : item.category} · Qty ${item.quantity}'
                '${item.unitPriceCents == null ? '' : ' · LKR ${formatCents(item.unitPriceCents!)} each'}',
              ),
              trailing: Text('LKR ${formatCents(item.amountCents)}'),
            ),
          const Divider(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Expense total',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              Text(
                'LKR ${formatCents(draft.itemsTotalCents)}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: !_saving && draft.canConfirm ? _save : null,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: Text(_saving ? 'Saving…' : 'Save verified expense'),
          ),
          const SizedBox(height: 8),
          Text(
            'Saving creates one expense and its item rows in a single database '
            'transaction. The item total must match the expense amount exactly.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
