import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../entry.dart';
import '../store.dart';
import '../security/android_secure_value_store.dart';
import '../security/device_key_vault.dart';
import '../security/backup_service.dart';
import 'dues_screen.dart';
import 'financial_accounts_screen.dart';
import 'budget_planner_screen.dart';
import 'recurring_bills_screen.dart';
import 'entry_form.dart';
import 'feature_screens.dart';
import 'sms_screen.dart';
import 'workspace_center_screen.dart';

const _ink = Color(0xFF172B4D);
const _muted = Color(0xFF758398);
const _teal = Color(0xFF087F8C);

String _money(int cents) => 'LKR ${formatCents(cents)}';

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key, required this.store});
  final Store store;

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  static const int _pageSize = 50;
  final ScrollController _scrollController = ScrollController();
  Timer? _searchDebounce;
  List<Entry> _entries = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _loadGeneration = 0;
  String _filter = 'All';
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load(reset: true);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _loading || _loadingMore || !_hasMore) return;
    if (_scrollController.position.extentAfter < 320) {
      _load();
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (!reset && (_loading || _loadingMore || !_hasMore)) return;
    final generation = ++_loadGeneration;
    final offset = reset ? 0 : _entries.length;
    if (mounted) {
      setState(() {
        if (reset) {
          _loading = true;
          _loadingMore = false;
          _hasMore = true;
          _entries = [];
        } else {
          _loadingMore = true;
        }
      });
    }
    try {
      final page = await widget.store.entriesPage(
        limit: _pageSize,
        offset: offset,
        query: _query,
        type: _filter,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        if (reset) {
          _entries = page;
          _loading = false;
        } else {
          _entries.addAll(page);
          _loadingMore = false;
        }
        _hasMore = page.length == _pageSize;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load transactions: $error')),
      );
    }
  }

  void _changeSearch(String value) {
    setState(() => _query = value.trim());
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _load(reset: true);
    });
  }

  void _changeFilter(String value) {
    setState(() => _filter = value);
    _load(reset: true);
  }

  Future<void> _edit(Entry entry) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EntryForm(store: widget.store, entry: entry),
    ));
    if (mounted) _load(reset: true);
  }

  Future<void> _delete(Entry entry) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this record?'),
        content: const Text('The record will be marked as deleted in the local ledger.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true) return;
    await widget.store.delete(entry.id);
    if (mounted) _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Transactions')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => EntryForm(store: widget.store),
          ));
          if (mounted) _load(reset: true);
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add record'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            onChanged: _changeSearch,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Search category, note or date',
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'All', label: Text('All')),
              ButtonSegment(value: 'Income', label: Text('Income')),
              ButtonSegment(value: 'Expense', label: Text('Expenses')),
            ],
            selected: {_filter},
            onSelectionChanged: (values) => _changeFilter(values.first),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _load(reset: true),
                  child: _entries.isEmpty
                      ? ListView(
                          controller: _scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 100),
                            Icon(Icons.receipt_long_outlined, size: 42, color: _muted),
                            SizedBox(height: 12),
                            Center(child: Text('No matching transactions')),
                          ],
                        )
                      : ListView.separated(
                          controller: _scrollController,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                          itemCount: _entries.length + (_loadingMore ? 1 : 0),
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            if (index >= _entries.length) {
                              return const Padding(
                                padding: EdgeInsets.all(16),
                                child: Center(child: CircularProgressIndicator()),
                              );
                            }
                            final entry = _entries[index];
                            return Card(child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: entry.isIncome ? const Color(0xFFE6F4ED) : const Color(0xFFFFEEEE),
                                child: Icon(
                                  entry.isIncome ? Icons.south_west_rounded : Icons.north_east_rounded,
                                  color: entry.isIncome ? const Color(0xFF16845B) : const Color(0xFFC45151),
                                ),
                              ),
                              title: Text(entry.category, style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(
                                '${entry.date}${entry.note.isEmpty ? '' : ' · ${entry.note}'}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: PopupMenuButton<String>(
                                onSelected: (value) => value == 'edit' ? _edit(entry) : _delete(entry),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                                ],
                              ),
                              isThreeLine: entry.note.isNotEmpty,
                              titleAlignment: ListTileTitleAlignment.center,
                              onTap: () => _edit(entry),
                            ));
                          },
                        ),
                ),
        ),
      ]),
    );
  }
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.store});
  final Store store;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late Future<List<Entry>> _entriesFuture;
  late Future<List<Entry>> _previousEntriesFuture;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  double _monthDragDelta = 0;

  @override
  void initState() {
    super.initState();
    // Fetch only the selected month instead of loading the entire ledger.
    _entriesFuture = widget.store.month(_monthKey);
    _previousEntriesFuture = widget.store.month(_previousMonthKey);
  }

  void _moveMonth(int step) {
    setState(() {
      _month = DateTime(_month.year, _month.month + step);
      _entriesFuture = widget.store.month(_monthKey);
      _previousEntriesFuture = widget.store.month(_previousMonthKey);
    });
  }

  String get _monthKey =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  String get _monthLabel =>
      '${_month.year} · ${_month.month.toString().padLeft(2, '0')}';

  String get _previousMonthKey {
    final previous = DateTime(_month.year, _month.month - 1);
    return '${previous.year}-${previous.month.toString().padLeft(2, '0')}';
  }

  String get _previousMonthLabel {
    final previous = DateTime(_month.year, _month.month - 1);
    return '${previous.year} · ${previous.month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Reports & analytics')),
    body: FutureBuilder<List<Entry>>(
      future: _entriesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Could not load reports: ${snapshot.error}'));
        }
        final monthRows = snapshot.data ?? const <Entry>[];
        var income = 0;
        var expenses = 0;
        final categories = <String, int>{};
        for (final e in monthRows) {
          if (e.isIncome) {
            income += e.amountCents;
          } else {
            expenses += e.amountCents;
            categories[e.category] = (categories[e.category] ?? 0) + e.amountCents;
          }
        }
        final sorted = categories.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final maxValue = sorted.isEmpty ? 1 : sorted.first.value;
        return GestureDetector(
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
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'MONTHLY REPORT',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous month',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _moveMonth(-1),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Text(_monthLabel,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: _ink)),
                  IconButton(
                    tooltip: 'Next month',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _moveMonth(1),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFF123B59), _teal]),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('SELECTED MONTH',
                      style: TextStyle(color: Colors.white70,
                        fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                    const SizedBox(height: 8),
                    Text(_money(income - expenses),
                      style: const TextStyle(color: Colors.white,
                        fontSize: 27, fontWeight: FontWeight.w800)),
                    const Text('Recorded net cash flow',
                      style: TextStyle(color: Colors.white70)),
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(child: _ReportMetric(
                        label: 'Income', amount: income,
                        color: const Color(0xFFB7F0D1))),
                      Expanded(child: _ReportMetric(
                        label: 'Expenses', amount: expenses,
                        color: const Color(0xFFFFD0D0))),
                    ]),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FutureBuilder<List<Entry>>(
                future: _previousEntriesFuture,
                builder: (context, previousSnapshot) {
                  if (previousSnapshot.connectionState == ConnectionState.waiting) {
                    return const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Loading previous-month comparison...'),
                      ),
                    );
                  }
                  if (previousSnapshot.hasError) {
                    return const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Previous-month comparison is unavailable.'),
                      ),
                    );
                  }
                  var previousIncome = 0;
                  var previousExpenses = 0;
                  for (final entry in previousSnapshot.data ?? const <Entry>[]) {
                    if (entry.isIncome) {
                      previousIncome += entry.amountCents;
                    } else {
                      previousExpenses += entry.amountCents;
                    }
                  }
                  final incomeChange = income - previousIncome;
                  final expenseChange = expenses - previousExpenses;
                  String signedMoney(int cents) =>
                      '${cents > 0 ? '+' : cents < 0 ? '−' : ''}${_money(cents.abs())}';
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Compared with $_previousMonthLabel',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: _ink,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Income change', style: TextStyle(color: _muted, fontSize: 11)),
                                    Text(signedMoney(incomeChange), style: const TextStyle(fontWeight: FontWeight.w800)),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Expense change', style: TextStyle(color: _muted, fontSize: 11)),
                                    Text(signedMoney(expenseChange), style: const TextStyle(fontWeight: FontWeight.w800)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Positive expense change means spending increased. This compares recorded transactions only.',
                            style: TextStyle(color: _muted, fontSize: 11, height: 1.35),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),
              const Text('Expense breakdown',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)),
              const SizedBox(height: 8),
              if (sorted.isEmpty)
                Card(child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text('No expenses recorded for $_monthLabel.'),
                ))
              else
                Card(child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    for (final item in sorted) Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(child: Text(item.key,
                              style: const TextStyle(fontWeight: FontWeight.w700))),
                            Text(_money(item.value),
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                          const SizedBox(height: 7),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: item.value / maxValue,
                              minHeight: 9,
                              backgroundColor: const Color(0xFFEAF0F4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ]),
                )),
              const SizedBox(height: 16),
              Text('Data coverage: ${monthRows.length} records in $_monthLabel, '
                '${entries.length} active records overall.',
                style: const TextStyle(color: _muted, fontSize: 12)),
              const SizedBox(height: 6),
              const Text(
                'These reports use transactions saved in this app. They are not bank-verified balances and do not include unrecorded cash, assets or liabilities.',
                style: TextStyle(color: _muted, fontSize: 12, height: 1.45)),
            ],
          ),
        );
      },
    ),
  );
}

class _ReportMetric extends StatelessWidget {
  const _ReportMetric({required this.label, required this.amount, required this.color});
  final String label;
  final int amount;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
    const SizedBox(height: 4),
    Text(_money(amount), style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 16)),
  ]);
}

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key, required this.store});
  final Store store;

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('More')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Manage your financial life', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _ink)),
        const SizedBox(height: 6),
        const Text('Bills, long-term planning, statement matching and app controls.', style: TextStyle(color: _muted)),
        const SizedBox(height: 16),
        _MoreTile(icon: Icons.account_balance_wallet_outlined, title: 'Monthly budget & plan', detail: 'Income target, category limits and month-end forecast',
          onTap: () => _open(context, BudgetPlannerScreen(store: store))),
        _MoreTile(icon: Icons.credit_card_rounded, title: 'Credit cards, loans & leases', detail: 'Outstanding balances and monthly commitments',
          onTap: () => _open(context, FinancialAccountsScreen(store: store))),
        _MoreTile(icon: Icons.event_note_rounded, title: 'Bills & due dates', detail: 'Upcoming bills, card payments and reminders',
          onTap: () => _open(context, DuesScreen(store: store))),
        _MoreTile(icon: Icons.event_repeat_rounded, title: 'Recurring bills', detail: 'Set monthly bills and generate upcoming due dates',
          onTap: () => _open(context, RecurringBillsScreen(store: store))),
        _MoreTile(icon: Icons.flag_rounded, title: 'Financial freedom', detail: 'Savings rate and long-term milestones',
          onTap: () => _open(context, FreedomScreen(store: store))),
        _MoreTile(icon: Icons.local_offer_outlined, title: 'Offers & promotions', detail: 'Review saved promotional messages separately from transactions',
          onTap: () => _open(context, SmsScreen(store: store))),
        _MoreTile(icon: Icons.compare_arrows_rounded, title: 'Statement matching', detail: 'Review the current import and reconciliation status',
          onTap: () => _open(context, StatementScreen(store: store))),
        _MoreTile(icon: Icons.people_alt_rounded, title: 'Workspace & family sharing', detail: 'Personal privacy, family members, devices and sync status',
          onTap: () => _open(context, const WorkspaceCenterScreen())),
        _MoreTile(icon: Icons.settings_rounded, title: 'Settings & security', detail: 'Data handling, backup status and feature readiness',
          onTap: () => _open(context, SettingsScreen(store: store))),
      ],
    ),
  );
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({required this.icon, required this.title, required this.detail, required this.onTap});
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: ListTile(
      leading: Container(width: 42, height: 42, decoration: BoxDecoration(color: const Color(0xFFEAF3F4), borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: _teal)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(detail),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
  );
}


class _BackupRestoreControls extends StatefulWidget {
  const _BackupRestoreControls({required this.store});
  final Store store;

  @override
  State<_BackupRestoreControls> createState() => _BackupRestoreControlsState();
}

class _BackupRestoreControlsState extends State<_BackupRestoreControls> {
  final BackupService _service = BackupService();
  bool _busy = false;

  Future<String?> _askPassphrase({required bool confirm}) async {
    final passphrase = TextEditingController();
    final repeated = TextEditingController();
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(confirm ? 'Create backup passphrase' : 'Enter backup passphrase'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('This passphrase is separate from your app unlock passphrase. If you lose it, this backup cannot be decrypted.'),
                const SizedBox(height: 14),
                TextField(
                  controller: passphrase,
                  obscureText: true,
                  maxLength: 1024,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Backup passphrase'),
                ),
                if (confirm)
                  TextField(
                    controller: repeated,
                    obscureText: true,
                    maxLength: 1024,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Confirm backup passphrase'),
                  ),
                if (error != null)
                  Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (passphrase.text.trim().length < 12 || passphrase.text.length > 1024) {
                  setDialogState(() => error = 'Use a passphrase between 12 and 1024 characters.');
                  return;
                }
                if (confirm && passphrase.text != repeated.text) {
                  setDialogState(() => error = 'The passphrases do not match.');
                  return;
                }
                Navigator.pop(dialogContext, passphrase.text);
              },
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
    passphrase.dispose();
    repeated.dispose();
    return result;
  }

  Future<void> _createBackup() async {
    final passphrase = await _askPassphrase(confirm: true);
    if (passphrase == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final saved = await _service.createBackup(widget.store, passphrase);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(saved
            ? 'Encrypted backup saved successfully.'
            : 'Backup export was cancelled.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    final passphrase = await _askPassphrase(confirm: false);
    if (passphrase == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final candidate = await _service.selectAndDecrypt(passphrase);
      if (!mounted) return;
      if (candidate == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Restore selection was cancelled.')),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Replace local financial data?'),
          content: Text(
            'Backup date: ' + candidate.exportedAt.toLocal().toString() + '\n' +
            'Database rows: ' + candidate.recordCount.toString() + '\n' +
            'Bill attachments: ' + candidate.attachmentCount.toString() + '\n\n' +
            'This will replace all current app records and message settings. '
            'Export a separate backup of your current data first if you may need it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Replace and restore'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final count = await _service.restore(widget.store, candidate);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restore completed. $count database rows restored.')),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed. Existing records were retained where validation failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Encrypted backup and restore', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text(
            'Create a password-protected file containing all local database tables and bill photos. '
            'The file stays wherever you choose in Android’s file picker; no cloud upload occurs.',
            style: TextStyle(color: _muted, height: 1.4, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _createBackup,
            icon: const Icon(Icons.lock_outline_rounded),
            label: const Text('Create encrypted backup'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _restoreBackup,
            icon: const Icon(Icons.restore_rounded),
            label: const Text('Restore encrypted backup'),
          ),
          if (_busy) const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Center(child: CircularProgressIndicator()),
          ),
          const SizedBox(height: 8),
          const Text(
            'Important: restore replaces the current local data. Keep the backup passphrase safe and test recovery before storing real financial information.',
            style: TextStyle(color: _muted, fontSize: 11, height: 1.4),
          ),
        ],
      ),
    ),
  );
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.store});
  final Store store;

  Future<void> _copyRecoveryEnvelope(BuildContext context) async {
    try {
      final envelope = await DeviceKeyVault(AndroidSecureValueStore()).recoveryEnvelopeJson();
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Recovery envelope'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('This encrypted envelope is only key-recovery material. It is not a database backup. Keep it separate from your recovery passphrase.'),
              const SizedBox(height: 12),
              SelectableText(envelope, style: const TextStyle(fontSize: 11)),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: envelope));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: const Text('Copy and close'),
            ),
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
          ],
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Recovery envelope is unavailable: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings & security')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _SettingsSection(title: 'Storage & privacy', items: [
          _SettingsItem(icon: Icons.phone_android_rounded, title: 'Local-first storage',
            detail: 'Your current records are stored on this phone. Cloud backup and multi-device sync are not connected.'),
          _SettingsItem(icon: Icons.lock_outline_rounded, title: 'Encryption status',
            detail: 'The app now requires a recovery passphrase at startup. SQLCipher database encryption and AES-GCM bill-photo encryption are wired into the feature branch, but the migration and device tests are still pending. Treat this as an unverified security build; do not enter real financial data yet.'),
          _SettingsItem(icon: Icons.password_rounded, title: 'Local authentication',
            detail: 'A recovery passphrase is required on every app launch. Repeated incorrect attempts trigger an increasing local lockout. Biometric unlock and automatic session timeout are not implemented yet.'),
          _SettingsItem(icon: Icons.backup_outlined, title: 'Backup and restore',
            detail: 'Manual clipboard backup is available. It is plain text and does not include bill photos. Treat it as sensitive information.'),
        ]),
        const SizedBox(height: 12),
        _BackupRestoreControls(store: store),
        SizedBox(height: 18),
        _SettingsSection(title: 'Automation & integrations', items: [
          _SettingsItem(icon: Icons.sms_outlined, title: 'SMS permissions',
            detail: 'Weekly WorkManager SMS capture is configured for a seven-day interval. Android may delay runs; it requires SMS permission. Verify it on the target phone before relying on it.'),
          _SettingsItem(icon: Icons.cloud_outlined, title: 'Cloud and email',
            detail: 'Google Drive sync, email import and statement file import are not connected yet.'),
          _SettingsItem(icon: Icons.auto_awesome_outlined, title: 'AI assistant',
            detail: 'Current observations are calculated locally from saved records. No external AI service is connected.'),
        ]),
        SizedBox(height: 18),
        const SizedBox(height: 18),
        ListTile(
          leading: const Icon(Icons.key_outlined),
          title: const Text('Copy recovery envelope'),
          subtitle: const Text('Export the encrypted key-recovery material. This is not a data backup.'),
          onTap: () => _copyRecoveryEnvelope(context),
        ),
        const SizedBox(height: 18),
        Text('Testing build', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)),
        SizedBox(height: 6),
        Text('This is a development build. Use synthetic or non-sensitive test records until database migration, key recovery, encrypted attachments, backup recovery and sync are tested on the target device.',
          style: TextStyle(color: _muted, height: 1.45)),
      ],
    ),
  );
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.items});
  final String title;
  final List<Widget> items;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)),
    const SizedBox(height: 8),
    Card(child: Column(children: [
      for (var i = 0; i < items.length; i++) ...[
        items[i],
        if (i != items.length - 1) const Divider(height: 1, indent: 60),
      ],
    ])),
  ]);
}

class _SettingsItem extends StatelessWidget {
  const _SettingsItem({required this.icon, required this.title, required this.detail});
  final IconData icon;
  final String title;
  final String detail;
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
    leading: Icon(icon, color: _teal),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: Text(detail, style: const TextStyle(height: 1.4, fontSize: 12)),
    isThreeLine: true,
  );
}
