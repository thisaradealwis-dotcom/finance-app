import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/due.dart';
import '../../core/design.dart';
import '../../records/models/entry.dart';
import '../reminders/reminders.dart';
import '../../core/store.dart';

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
  bool _loading = true;
  String? _error;
  bool _allowed = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dues = await widget.store.unpaidDues();
      await syncReminders(widget.store);
      final allowed = await notificationsAllowed();
      if (mounted) setState(() {
        _dues = dues;
        _allowed = allowed;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() {
        _error = 'Could not load bills: $error';
        _loading = false;
      });
    }
  }

  Future<void> _edit([Due? current]) async {
    final due = await showDialog<Due>(
      context: context,
      builder: (_) => _DueDialog(initial: current),
    );
    if (due == null) return;
    try {
      await widget.store.saveDue(due);
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save bill: $error')),
        );
      }
    }
  }

  Future<void> _change(Due d, {bool paid = false, bool deleted = false}) async {
    try {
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
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update bill: $error')),
        );
      }
    }
  }

  /// Opens the phone calendar with an event at 9 am the day before.
  /// The user must save the event in the calendar app to activate it.
  Future<void> _addCalendarEvent(Due d) async {
    final when = DateTime(d.date.year, d.date.month, d.date.day - 1, 9);
    try {
      await _calendar.invokeMethod('add', {
        'title': 'Pay ${d.title}: LKR ${formatCents(d.amountCents)}',
        'millis': when.millisecondsSinceEpoch,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Calendar opened. Save the event to activate the reminder.')),
      );
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open calendar: ${e.message}')));
    } on MissingPluginException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Calendar integration is unavailable on this build.')),
      );
    }
  }

  Future<void> _turnOn() async {
    final ok = await allowNotifications();
    if (!mounted) return;
    setState(() => _allowed = ok);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Allow notifications for My Finance in the phone settings.'),
      ));
    }
  }

  String _when(Due d) {
    final days = d.daysLeft(DateTime.now());
    if (days < 0) return 'OVERDUE or unconfirmed, was due ${formatDate(d.date)}';
    if (days == 0) return 'DUE TODAY';
    return 'Due ${formatDate(d.date)} ($days days)';
  }

  Future<void> _confirmDelete(Due d) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this bill?'),
        content: Text(d.title),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Keep bill')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('Delete bill',
                  style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ],
      ),
    );
    if (yes == true && mounted) await _change(d, deleted: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bills & due dates'),
        actions: [
          IconButton(
            tooltip: 'Test reminder',
            icon: const Icon(Icons.notifications_active_outlined),
            onPressed: () async {
              if (!_allowed) await _turnOn();
              if (_allowed) await testReminder();
            },
          ),
        ],
      ),
      bottomNavigationBar: _allowed
          ? null
          : SafeArea(
              child: ListTile(
                title: const Text('Bill reminders are off'),
                trailing: TextButton(onPressed: _turnOn, child: const Text('Turn on')),
              ),
            ),
      floatingActionButton: _dues.isEmpty ? null : FloatingActionButton.extended(
        onPressed: _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add bill'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : _dues.isEmpty
                  ? ListView(children: [
                      EmptyState(
                        icon: Icons.event_available_rounded,
                        title: 'Nothing to pay',
                        message: 'Add a bill to be reminded before it is due. Bills found in SMS also appear here.',
                        action: 'Add bill',
                        onAction: () => _edit(),
                      ),
                    ])
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 96),
                      children: [
                        for (final d in _dues)
                          ListTile(
                            title: Text('${d.title}: LKR ${formatCents(d.amountCents)}'),
                            subtitle: Text([
                              _when(d),
                              if (d.minimumCents != null)
                                'minimum ${formatCents(d.minimumCents!)}',
                            ].join(', ')),
                            onTap: () => _edit(d),
                            trailing: PopupMenuButton<String>(
                              onSelected: (choice) {
                                if (choice == 'edit') _edit(d);
                                if (choice == 'calendar') _addCalendarEvent(d);
                                if (choice == 'paid') _change(d, paid: true);
                                if (choice == 'delete') _confirmDelete(d);
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'edit', child: Text('Edit bill')),
                                PopupMenuItem(
                                  value: 'calendar',
                                  child: Text('Add calendar reminder'),
                                ),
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
  const _DueDialog({this.initial});

  final Due? initial;

  @override
  State<_DueDialog> createState() => _DueDialogState();
}

class _DueDialogState extends State<_DueDialog> {
  late final TextEditingController _title;
  late final TextEditingController _amount;
  late final TextEditingController _minimum;
  late DateTime _date;
  String? _error;

  @override
  void initState() {
    super.initState();
    final due = widget.initial;
    _title = TextEditingController(text: due?.title ?? '');
    _amount = TextEditingController(
      text: due == null ? '' : formatCents(due.amountCents),
    );
    _minimum = TextEditingController(
      text: due?.minimumCents == null ? '' : formatCents(due!.minimumCents!),
    );
    _date = due?.date ?? DateTime.now();
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _minimum.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  void _save() {
    final cents = parseCents(_amount.text);
    final minimumText = _minimum.text.trim();
    final minimum = minimumText.isEmpty ? null : parseCents(minimumText);
    if (_title.text.trim().isEmpty || cents == null || cents <= 0) {
      setState(() => _error = 'Enter a bill name and a valid amount.');
      return;
    }
    if (minimumText.isNotEmpty &&
        (minimum == null || minimum < 0 || minimum > cents)) {
      setState(() => _error = 'Minimum payment must not exceed the bill amount.');
      return;
    }
    final old = widget.initial;
    Navigator.pop(
      context,
      Due(
        id: old?.id ?? newId(),
        title: _title.text.trim(),
        amountCents: cents,
        date: _date,
        minimumCents: minimum,
        paid: old?.paid ?? false,
        deleted: old?.deleted ?? false,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? 'Add bill' : 'Edit bill'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Name, e.g. Bike lease'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Total amount (LKR)'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _minimum,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: 'Minimum payment (optional)'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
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
        FilledButton(onPressed: _save, child: const Text('Save bill')),
      ],
    );
  }
}
