import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backup.dart';
import '../entry.dart';
import '../export.dart';
import '../due.dart';
import '../store.dart';
import 'dues_screen.dart';
import 'entry_form.dart';
import 'sms_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});
  final Store store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _navy = Color(0xFF172B4D);
  static const _teal = Color(0xFF087F8C);
  static const _muted = Color(0xFF758398);
  static const _reminders = MethodChannel('finance/reminders');

  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Entry> _entries = [];
  List<Due> _upcomingDues = [];
  List<Map<String, Object?>> _accounts = [];
  String _transactionSearch = '';
  bool _loading = true;
  int _loadGeneration = 0;
  double _monthDragDelta = 0;
  String? _error;

  String get _monthKey => formatDate(_month).substring(0, 7);
  String get _monthLabel => '${_month.year} · ${_month.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final key = _monthKey;
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      await widget.store.generateRecurringDues();
      final results = await Future.wait([
        widget.store.month(key),
        widget.store.unpaidDues(),
        widget.store.financialAccounts(),
      ]);
      final entries = results[0] as List<Entry>;
      final dues = results[1] as List<Due>;
      final accounts = results[2] as List<Map<String, Object?>>;
      if (!mounted || generation != _loadGeneration || key != _monthKey) return;
      if (mounted) {
        setState(() {
          _entries = entries;
          _upcomingDues = dues;
          _accounts = accounts;
          _loading = false;
        });
        unawaited(_scheduleDueReminders(dues));
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration && key == _monthKey) {
        setState(() { _error = 'Could not load records: $error'; _loading = false; });
      }
    }
  }

  void _moveMonth(int step) {
    setState(() { _month = DateTime(_month.year, _month.month + step); _entries = []; });
    _load();
  }

  Future<void> _scheduleDueReminders(List<Due> dues) async {
    final now = DateTime.now();
    for (final due in dues) {
      final reminderAt = dueReminderTime(due);
      if (!reminderAt.isAfter(now)) continue;
      try {
        await _reminders.invokeMethod<void>('schedule', {
          'id': due.id,
          'title': 'Payment due tomorrow',
          'body': '${due.title} • LKR ${formatCents(due.amountCents)}',
          'millis': reminderAt.millisecondsSinceEpoch,
        });
      } on PlatformException {
        // In-app due visibility remains available if background scheduling fails.
      } on MissingPluginException {
        return;
      } catch (_) {
        // Reminder scheduling is optional and must never block the dashboard.
      }
    }
  }

  Future<void> _enableReminders() async {
    try {
      final granted = await _reminders.invokeMethod<bool>('requestPermission') ?? false;
      if (!mounted) return;
      if (granted) {
        await _scheduleDueReminders(_upcomingDues);
        _say('Phone reminders enabled for upcoming unpaid bills.');
      } else {
        _say('Notification permission was not granted. You can still use calendar reminders.');
      }
    } on PlatformException catch (error) {
      if (mounted) _say('Could not enable reminders: ${error.message}');
    } on MissingPluginException {
      if (mounted) _say('Phone reminders are unavailable in this build.');
    }
  }

  Future<void> _openForm([Entry? entry]) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EntryForm(store: widget.store, entry: entry),
    ));
    if (mounted) await _load();
  }

  Future<void> _openSms() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SmsScreen(store: widget.store),
    ));
    if (mounted) await _load();
  }

  Future<void> _openDues() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DuesScreen(store: widget.store),
    ));
    if (mounted) await _load();
  }

  Future<bool> _confirmClipboardExport(String title) async {
    if (!mounted) return false;
    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: const Text(
          'This copies personal financial information to the clipboard. '
          'Other apps may be able to access clipboard contents. Continue only on a trusted device.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
        ],
      ),
    ) ?? false;
  }

  Future<void> _export() async {
    if (!await _confirmClipboardExport('Copy financial spreadsheet?')) return;
    try {
      final entries = await widget.store.all();
      await Clipboard.setData(ClipboardData(text: toCsv(entries)));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Copied ${entries.length} records. Paste them into a spreadsheet.'),
      ));
    } catch (error) {
      if (mounted) _say('Could not export records: $error');
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copyBackup() async {
    if (!await _confirmClipboardExport('Copy plain-text backup?')) return;
    try {
      final backup = await widget.store.backup();
      await Clipboard.setData(ClipboardData(text: backup.encode()));
      if (mounted) _say('Backup copied. It is plain text and contains financial data; store it securely.');
    } catch (error) {
      if (mounted) _say('Could not make a backup: $error');
    }
  }

  Future<void> _restore() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final backup = Backup.decode(data?.text ?? '');
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Restore this backup?'),
          content: Text('${backup.entries.length} records and ${backup.dues.length} bills. '
              'Newer changes on this phone are kept. Bill photos are not included. The backup is plain text; keep it private.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
          ],
        ),
      );
      if (yes != true) return;
      final changed = await widget.store.restore(backup);
      if (!mounted) return;
      _say('Restored $changed rows.');
      await _load();
    } on FormatException {
      if (mounted) _say('Copy the whole backup text first, then try again.');
    } catch (error) {
      if (mounted) _say('Could not restore: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    var income = 0;
    var expense = 0;
    for (final e in _entries) {
      if (e.isIncome) { income += e.amountCents; } else { expense += e.amountCents; }
    }
    final balance = income - expense;
    final query = _transactionSearch.trim().toLowerCase();
    final visibleEntries = _entries.where((entry) {
      if (query.isEmpty) return true;
      return entry.category.toLowerCase().contains(query) ||
          entry.note.toLowerCase().contains(query) ||
          entry.date.toLowerCase().contains(query) ||
          formatCents(entry.amountCents).contains(query);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('My Finance'),
            Text('PERSONAL MONEY MANAGER', style: TextStyle(
              fontSize: 9, letterSpacing: 1.35, fontWeight: FontWeight.w700,
              color: _muted,
            )),
          ],
        ),
        actions: [
          IconButton(tooltip: 'Bills and due dates', icon: const Icon(Icons.event_note_rounded), onPressed: _openDues),
          IconButton(tooltip: 'Import from SMS', icon: const Icon(Icons.sms_outlined), onPressed: _openSms),
          PopupMenuButton<String>(
            tooltip: 'Backup and export',
            icon: const Icon(Icons.more_vert),
            onSelected: (choice) {
              if (choice == 'csv') _export();
              if (choice == 'backup') _copyBackup();
              if (choice == 'restore') _restore();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'backup', child: Text('Copy backup')),
              PopupMenuItem(value: 'restore', child: Text('Restore backup')),
              PopupMenuItem(value: 'csv', child: Text('Copy spreadsheet (CSV)')),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : _openForm,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add record'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) => _monthDragDelta = 0,
              onHorizontalDragUpdate: (details) {
                _monthDragDelta += details.delta.dx;
              },
              onHorizontalDragEnd: (details) {
                final distance = _monthDragDelta;
                _monthDragDelta = 0;
                final velocity = details.primaryVelocity ?? 0;
                if (distance.abs() >= 45 || velocity.abs() >= 350) {
                  final direction = distance.abs() >= 45 ? distance : velocity;
                  _moveMonth(direction < 0 ? 1 : -1);
                }
              },
              child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Text('MONTH OVERVIEW', style: TextStyle(
                        color: _muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.1,
                      )),
                      const Spacer(),
                      IconButton(visualDensity: VisualDensity.compact, tooltip: 'Previous month',
                        onPressed: () => _moveMonth(-1), icon: const Icon(Icons.chevron_left_rounded)),
                      Text(_monthLabel, style: const TextStyle(fontWeight: FontWeight.w800, color: _navy)),
                      IconButton(visualDensity: VisualDensity.compact, tooltip: 'Next month',
                        onPressed: () => _moveMonth(1), icon: const Icon(Icons.chevron_right_rounded)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF123B59), Color(0xFF087F8C)],
                        begin: Alignment.topLeft, end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [BoxShadow(
                        color: Color(0x22087F8C), blurRadius: 18, offset: Offset(0, 8),
                      )],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('MONTHLY NET CASH FLOW', style: TextStyle(
                          color: Color(0xFFD6E9ED), fontSize: 10,
                          fontWeight: FontWeight.w800, letterSpacing: 1.3,
                        )),
                        const SizedBox(height: 8),
                        Text('LKR ${formatCents(balance)}', maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        const Text('Income minus expenses for the selected month; not your bank balance.',
                          style: TextStyle(color: Color(0xFFD6E9ED), fontSize: 10)),
                        const SizedBox(height: 18),
                        Row(children: [
                          Expanded(child: _metric('Income', income, Icons.south_west_rounded)),
                          Container(width: 1, height: 38, color: Colors.white24),
                          const SizedBox(width: 16),
                          Expanded(child: _metric('Expenses', expense, Icons.north_east_rounded)),
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.cloud_off_rounded, size: 40, color: _muted),
                            const SizedBox(height: 12),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            OutlinedButton(onPressed: _load, child: const Text('Try again')),
                          ]),
                        ))
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 112),
                            children: [
                              _commitmentsOverview(),
                              const SizedBox(height: 12),
                              TextField(
                                onChanged: (value) => setState(() => _transactionSearch = value),
                                decoration: InputDecoration(
                                  hintText: 'Search this month by category, note, date or amount',
                                  prefixIcon: const Icon(Icons.search),
                                  suffixIcon: _transactionSearch.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Clear search',
                                          onPressed: () => setState(() => _transactionSearch = ''),
                                          icon: const Icon(Icons.close),
                                        ),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 14),
                              if (_entries.isEmpty)
                                _emptyState()
                              else if (visibleEntries.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Center(child: Text('No transactions match your search.')),
                                )
                              else ...[
                                Row(children: [
                                  const Text('Recent transactions', style: TextStyle(
                                    fontSize: 17, fontWeight: FontWeight.w800, color: _navy,
                                  )),
                                  const Spacer(),
                                  Text('${visibleEntries.length} of ${_entries.length} records', style: const TextStyle(
                                    color: _muted, fontSize: 12, fontWeight: FontWeight.w600,
                                  )),
                                ]),
                                const SizedBox(height: 10),
                                Card(child: Column(children: [
                                  for (var i = 0; i < visibleEntries.length; i++) ...[
                                    _transactionTile(visibleEntries[i]),
                                    if (i != visibleEntries.length - 1)
                                      const Divider(height: 1, indent: 68, endIndent: 14),
                                  ],
                                ])),
                              ],
                            ],
                          )
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _commitmentsOverview() {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final overdue = _upcomingDues.where((d) => d.date.isBefore(day)).toList();
    final dueSoon = _upcomingDues.where((d) {
      final days = d.date.difference(day).inDays;
      return days >= 0 && days <= 7;
    }).toList();
    final debt = _accounts.fold<int>(0,
      (sum, a) => sum + (a['outstanding_cents'] as int));
    final monthly = _accounts.fold<int>(0,
      (sum, a) => sum + ((a['monthly_payment_cents'] as int?) ?? 0));
    final attention = [...overdue, ...dueSoon]
      ..sort((a, b) => a.date.compareTo(b.date));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(child: Text('FINANCIAL COMMITMENTS',
          style: TextStyle(color: _muted, fontSize: 11,
            fontWeight: FontWeight.w800, letterSpacing: 1.1))),
        TextButton(onPressed: _openDues, child: const Text('View all')),
        IconButton(
          tooltip: 'Enable phone reminders',
          onPressed: _enableReminders,
          icon: const Icon(Icons.notifications_active_outlined, color: _teal),
        ),
      ]),
      Row(children: [
        _summaryTile('Overdue', overdue.length,
          Icons.warning_amber_rounded, overdue.isNotEmpty ? const Color(0xFFC45151) : _muted),
        const SizedBox(width: 8),
        _summaryTile('Due in 7 days', dueSoon.length,
          Icons.event_available_rounded, _teal),
      ]),
      const SizedBox(height: 8),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.account_balance_wallet_outlined, color: _teal),
            const SizedBox(width: 8),
            const Expanded(child: Text('Outstanding debt',
              style: TextStyle(fontWeight: FontWeight.w700, color: _navy))),
            Text('LKR ${formatCents(debt)}',
              style: const TextStyle(fontWeight: FontWeight.w800, color: _navy)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            const Icon(Icons.payments_outlined, color: _muted, size: 20),
            const SizedBox(width: 8),
            const Expanded(child: Text('Monthly commitments',
              style: TextStyle(color: _muted, fontSize: 12))),
            Text('LKR ${formatCents(monthly)}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          ]),
          if (attention.isNotEmpty) ...[
            const Divider(height: 22),
            const Text('Needs attention',
              style: TextStyle(fontWeight: FontWeight.w800, color: _navy)),
            const SizedBox(height: 6),
            for (final due in attention.take(4))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(
                  due.date.isBefore(day) ? Icons.error_outline_rounded : Icons.schedule_rounded,
                  color: due.date.isBefore(day) ? const Color(0xFFC45151) : _teal,
                ),
                title: Text(due.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(due.date.isBefore(day)
                  ? 'Overdue • ${formatDate(due.date)}'
                  : due.date.isAtSameMomentAs(day)
                    ? 'Due today'
                    : 'Due ${formatDate(due.date)}'),
                trailing: Text('LKR ${formatCents(due.amountCents)}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                onTap: _openDues,
              ),
          ] else
            const Padding(padding: EdgeInsets.only(top: 10),
              child: Text('No unpaid bills due within the next 7 days.',
                style: TextStyle(color: _muted, fontSize: 12))),
        ],
      ))),
    ]);
  }

  Widget _summaryTile(String label, int count, IconData icon, Color color) =>
    Expanded(child: Card(child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      child: Row(children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$count', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
          Text(label, style: const TextStyle(fontSize: 11, color: _muted)),
        ])),
      ]),
    )));

  Widget _metric(String label, int cents, IconData icon) => Row(children: [
    Container(
      width: 32, height: 32,
      decoration: BoxDecoration(color: Colors.white.withOpacity(0.15), borderRadius: BorderRadius.circular(10)),
      child: Icon(icon, size: 17, color: Colors.white),
    ),
    const SizedBox(width: 9),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: Color(0xFFD6E9ED), fontSize: 11)),
      const SizedBox(height: 2),
      Text('LKR ${formatCents(cents)}', maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
    ])),
  ]);

  Widget _transactionTile(Entry e) {
    final positive = e.isIncome;
    final color = positive ? const Color(0xFF16845B) : const Color(0xFFD45D55);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      leading: Container(
        width: 42, height: 42,
        decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(14)),
        child: Icon(positive ? Icons.south_west_rounded : Icons.north_east_rounded, color: color, size: 20),
      ),
      title: Text(e.category, style: const TextStyle(fontWeight: FontWeight.w700, color: _navy)),
      subtitle: Text([e.date, if (e.note.isNotEmpty) e.note].join('  ·  '),
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: _muted, fontSize: 11)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (e.billFile.isNotEmpty)
          const Padding(padding: EdgeInsets.only(right: 5),
            child: Icon(Icons.receipt_long_rounded, size: 17, color: _muted)),
        Text('${positive ? '+' : '−'} ${formatCents(e.amountCents)}',
          style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
      ]),
      onTap: () => _openForm(e),
    );
  }

  Widget _emptyState() => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
      child: Column(children: [
        Container(width: 68, height: 68,
          decoration: BoxDecoration(color: const Color(0xFFE5F3F3), borderRadius: BorderRadius.circular(22)),
          child: const Icon(Icons.account_balance_wallet_outlined, size: 34, color: _teal)),
        const SizedBox(height: 16),
        const Text('Your month starts here', style: TextStyle(
          color: _navy, fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 7),
        const Text(
          'Add your first income or expense to see your money clearly. You can also import eligible transactions from SMS.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted, height: 1.45, fontSize: 13),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(onPressed: _openForm, icon: const Icon(Icons.add_rounded),
          label: const Text('Add your first record')),
        const SizedBox(height: 8),
        TextButton.icon(onPressed: _openSms, icon: const Icon(Icons.sms_outlined),
          label: const Text('Import from SMS')),
      ]),
    ),
  );
}
