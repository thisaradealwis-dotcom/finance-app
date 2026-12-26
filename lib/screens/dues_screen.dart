import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../due.dart';
import '../entry.dart';
import '../store.dart';

/// Bills and card payments that are still to be paid.
class DuesScreen extends StatefulWidget {
  const DuesScreen({super.key, required this.store});

  final Store store;

  @override
  State<DuesScreen> createState() => _DuesScreenState();
}

class _DuesScreenState extends State<DuesScreen> {
  static const _calendar = MethodChannel('finance/calendar');

  List<Due> _dues = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final dues = await widget.store.unpaidDues();
    if (mounted) setState(() => _dues = dues);
  }

  Future<void> _add() async {
    final due = await showDialog<Due>(context: context, builder: (_) => const _DueDialog());
    if (due == null) return;
    await widget.store.saveDue(due);
    await _load();
  }

  Future<void> _change(Due d, {bool paid = false, bool deleted = false}) async {
    await widget.store.saveDue(Due(
      id: d.id,
      title: d.title,
      amountCents: d.amountCents,
      date: d.date,
      minimumCents: d.minimumCents,
      paid: paid,
      deleted: deleted,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await _load();
  }

  /// Opens the phone calendar with a reminder at 9 am the day before.
  Future<void> _remind(Due d) async {
    final when = DateTime(d.date.year, d.date.month, d.date.day - 1, 9);
    try {
      await _calendar.invokeMethod('add', {
        'title': 'Pay ${d.title}: LKR ${formatCents(d.amountCents)}',
        'millis': when.millisecondsSinceEpoch,
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('No calendar app: ${e.message}')));
    }
  }

  String _when(Due d) {
    final days = d.daysLeft(DateTime.now());
    if (days < 0) return 'OVERDUE or unconfirmed, was due ${formatDate(d.date)}';
    if (days == 0) return 'DUE TODAY';
    return 'Due ${formatDate(d.date)} ($days days)';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('To pay')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('Add bill'),
      ),
      body: _dues.isEmpty
          ? const Center(child: Text('Nothing to pay. Add a bill or read SMS.'))
          : ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                for (final d in _dues)
                  ListTile(
                    title: Text('${d.title}: LKR ${formatCents(d.amountCents)}'),
                    subtitle: Text([
                      _when(d),
                      if (d.minimumCents != null) 'minimum ${formatCents(d.minimumCents!)}',
                    ].join(', ')),
                    trailing: PopupMenuButton<String>(
                      onSelected: (choice) {
                        if (choice == 'remind') _remind(d);
                        if (choice == 'paid') _change(d, paid: true);
                        if (choice == 'delete') _change(d, deleted: true);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'remind', child: Text('Remind me')),
                        PopupMenuItem(value: 'paid', child: Text('Mark as paid')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _DueDialog extends StatefulWidget {
  const _DueDialog();

  @override
  State<_DueDialog> createState() => _DueDialogState();
}

class _DueDialogState extends State<_DueDialog> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  DateTime _date = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  void _save() {
    final cents = parseCents(_amount.text);
    if (_title.text.trim().isEmpty || cents == null || cents == 0) {
      setState(() => _error = 'Enter a name and an amount');
      return;
    }
    Navigator.pop(
      context,
      Due(
        id: newId(),
        title: _title.text.trim(),
        amountCents: cents,
        date: _date,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add bill'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'Name, e.g. Bike lease'),
            ),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: 'Amount (LKR)', errorText: _error),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today),
              title: Text('Due ${formatDate(_date)}'),
              onTap: _pickDate,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
