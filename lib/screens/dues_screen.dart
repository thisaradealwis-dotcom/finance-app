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
  static const _reminders = MethodChannel('finance/reminders');

  List<Due> _dues = [];
  bool _loading = true;
  String _filter = 'all';
  String? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dues = await widget.store.unpaidDues();
      if (mounted && generation == _loadGeneration) setState(() {
        _dues = dues;
        _loading = false;
      });
    } catch (error) {
      if (mounted && generation == _loadGeneration) setState(() {
        _error = 'Could not load bills: $error';
        _loading = false;
      });
    }
  }

  Future<void> _enablePhoneReminders() async {
    try {
      final granted = await _reminders.invokeMethod<bool>('requestPermission') ?? false;
      if (!granted) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Notification permission was not granted.')),
        );
        return;
      }
      var scheduled = 0;
      final now = DateTime.now();
      for (final due in _dues) {
        final reminderAt = dueReminderTime(due);
        if (!reminderAt.isAfter(now)) continue;
        await _reminders.invokeMethod<void>('schedule', {
          'id': due.id,
          'title': 'Payment due tomorrow',
          'body': '${due.title} • LKR ${formatCents(due.amountCents)}',
          'millis': reminderAt.millisecondsSinceEpoch,
        });
        scheduled++;
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$scheduled phone reminder(s) scheduled for 9:00 am on the day before payment.')),
      );
    } on PlatformException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not enable reminders: ${error.message}')),
      );
    } on MissingPluginException {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Phone reminders are unavailable in this build.')),
      );
    }
  }

  Future<void> _scheduleReminder(Due due) async {
    final reminderAt = dueReminderTime(due);
    try {
      if (due.paid || due.deleted || !reminderAt.isAfter(DateTime.now())) {
        await _reminders.invokeMethod<void>('cancel', {'id': due.id});
        return;
      }
      await _reminders.invokeMethod<void>('schedule', {
        'id': due.id,
        'title': 'Payment due tomorrow',
        'body': '${due.title} • LKR ${formatCents(due.amountCents)}',
        'millis': reminderAt.millisecondsSinceEpoch,
      });
    } on PlatformException {
      // Reminder delivery is optional; the in-app due list remains authoritative.
    } on MissingPluginException {
      // Older builds may not have the reminder channel.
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
      await _scheduleReminder(due);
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
      if (paid || deleted) {
        try {
          await _reminders.invokeMethod<void>('cancel', {'id': d.id});
        } on PlatformException {
          // A stale notification is less harmful than blocking the bill update.
        } on MissingPluginException {
          // Older builds may not include reminder scheduling.
        }
      }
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

  String _when(Due d) {
    final days = d.daysLeft(DateTime.now());
    if (days < 0) return 'OVERDUE or unconfirmed, was due ${formatDate(d.date)}';
    if (days == 0) return 'DUE TODAY';
    return 'Due ${formatDate(d.date)} ($days days)';
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final startOfToday = DateTime(today.year, today.month, today.day);
    final visibleDues = _dues.where((due) {
      if (_filter == 'overdue') return due.date.isBefore(startOfToday);
      if (_filter == 'upcoming') return !due.date.isBefore(startOfToday);
      return true;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bills & due dates'),
        actions: [
          IconButton(
            tooltip: 'Enable phone reminders',
            onPressed: _loading ? null : _enablePhoneReminders,
            icon: const Icon(Icons.notifications_active_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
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
                  ? const Center(child: Text('Nothing to pay. Add a bill or read SMS.'))
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 96),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                          child: Wrap(
                            spacing: 8,
                            children: [
                              ChoiceChip(
                                label: Text('All (${_dues.length})'),
                                selected: _filter == 'all',
                                onSelected: (_) => setState(() => _filter = 'all'),
                              ),
                              ChoiceChip(
                                label: Text('Overdue (${_dues.where((d) => d.date.isBefore(startOfToday)).length})'),
                                selected: _filter == 'overdue',
                                onSelected: (_) => setState(() => _filter = 'overdue'),
                              ),
                              ChoiceChip(
                                label: Text('Upcoming (${_dues.where((d) => !d.date.isBefore(startOfToday)).length})'),
                                selected: _filter == 'upcoming',
                                onSelected: (_) => setState(() => _filter = 'upcoming'),
                              ),
                            ],
                          ),
                        ),
                        if (visibleDues.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: Text('No bills in this category.')),
                          ),
                        for (final d in visibleDues)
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
                                if (choice == 'delete') _change(d, deleted: true);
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
              decoration: const InputDecoration(labelText: 'Name, e.g. Bike lease'),
            ),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Total amount (LKR)'),
            ),
            TextField(
              controller: _minimum,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
