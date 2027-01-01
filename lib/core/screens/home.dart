import 'package:flutter/material.dart';

import '../app_files.dart';
import '../backup.dart';
import '../../bills/services/bills.dart';
import '../design.dart';
import '../../bills/models/due.dart';
import '../../records/models/entry.dart';
import '../../tax/screens/tax_reporting_screen.dart';
import '../files.dart';
import '../../advisor/home_cards/home_cards.dart';
import '../../advisor/insights/insights.dart';
import '../../bills/reminders/reminders.dart';
import '../store.dart';
import 'backup_actions.dart';
import 'backup_screen.dart';
import '../../bills/screens/bills_screen.dart';
import 'complete_modules.dart';
import 'customise_screen.dart';
import '../../bills/screens/dues_screen.dart';
import '../../inbox/screens/email_screen.dart';
import '../../records/screens/entry_form.dart';
import 'feature_screens.dart';
import '../../advisor/screens/goals_screen.dart';
import '../../advisor/screens/offers_screen.dart';
import '../../inbox/screens/sms_screen.dart';
import '../../inbox/screens/statement_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});
  final Store store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {

  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Entry> _all = [];
  List<Due> _dues = [];
  List<Map<String, Object?>> _accounts = [];
  List<Map<String, Object?>> _offers = [];
  Set<String> _skipped = {};
  var _layout = HomeLayout.standard();
  bool _loading = true;
  String? _error;
  int _lastBackup = 0;

  String get _monthKey => formatDate(_month).substring(0, 7);
  String get _monthLabel => '${_month.year} · ${_month.month.toString().padLeft(2, '0')}';
  List<Entry> get _entries => [for (final e in _all) if (e.date.startsWith(_monthKey)) e];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _error = null);
    try {
      final layout = await HomeLayout.load();
      final all = await widget.store.all();
      final dues = await widget.store.unpaidDues();
      final accounts = await widget.store.financialAccounts();
      final offers = await widget.store.smsOffers();
      final skipped = await readAppJson(skippedBillsFile);
      final lastBackup = await lastBackupMillis();
      // Bills may have come from SMS or a restore since the last look.
      await syncReminders(widget.store);
      if (mounted) {
        setState(() {
          _layout = layout;
          _all = all;
          _dues = dues;
          _accounts = accounts;
          _offers = offers;
          _skipped = {...((skipped['ids'] as List?) ?? const []).whereType<String>()};
          _lastBackup = lastBackup;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted) setState(() { _error = 'Could not load records: $error'; _loading = false; });
    }
  }

  void _moveMonth(int step) =>
      setState(() => _month = DateTime(_month.year, _month.month + step));

  /// Opens a screen, then reads again what it may have changed.
  Future<void> _go(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) await _load();
  }

  Future<void> _openForm([Entry? entry]) => _go(EntryForm(store: widget.store, entry: entry));

  Future<void> _openSms() => _go(SmsScreen(store: widget.store));

  Future<void> _menu(String choice) async {
    if (choice == 'customise') {
      await _go(CustomiseScreen(layout: _layout));
      return;
    }
    if (choice == 'csv') await copyCsv(context, widget.store);
    if (choice == 'backup') await copyBackup(context, widget.store);
    var changed = false;
    if (choice == 'save') changed = await saveBackup(context, widget.store);
    if (mounted && choice == 'open') changed = await restoreFile(context, widget.store);
    if (mounted && choice == 'restore') changed = await restoreCopied(context, widget.store);
    if (changed && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(
        title: const Text('My Finance'),
        actions: [
          IconButton(tooltip: 'Bills and due dates', icon: const Icon(Icons.event_note_rounded),
            onPressed: () => _go(DuesScreen(store: widget.store))),
          IconButton(tooltip: 'Bank statements', icon: const Icon(Icons.upload_file_outlined),
            onPressed: () => _go(StatementScreen(store: widget.store))),
          IconButton(tooltip: 'Import from SMS', icon: const Icon(Icons.sms_outlined), onPressed: _openSms),
          PopupMenuButton<String>(
            tooltip: 'Backup and export',
            icon: const Icon(Icons.more_vert),
            onSelected: _menu,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'save', child: Text('Save backup to a file')),
              PopupMenuItem(value: 'open', child: Text('Restore from a file')),
              PopupMenuItem(value: 'backup', child: Text('Copy backup')),
              PopupMenuItem(value: 'restore', child: Text('Restore copied backup')),
              PopupMenuItem(value: 'csv', child: Text('Copy spreadsheet (CSV)')),
              PopupMenuItem(value: 'customise', child: Text('Customise Home')),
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
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.error_outline_rounded, size: 40, color: mutedToneFor(context)),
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
                        if (_all.isNotEmpty && backupIsOld(_lastBackup, DateTime.now()))
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.warning_amber_rounded, color: Color(0xFFB26A00)),
                            title: Text(_lastBackup == 0 ? 'No backup file yet' : 'Backup is over a week old'),
                            trailing: TextButton(onPressed: () => _menu('save'), child: const Text('Back up')),
                          ),
                        if (_all.isEmpty) _emptyState(),
                        for (final card in _layout.visible) _card(card),
                        TextButton.icon(
                          onPressed: () => _menu('customise'),
                          icon: const Icon(Icons.tune_rounded),
                          label: const Text('Customise Home'),
                        ),
                      ],
                    ),
                  ),
      ),
    );

  Widget _spaced(Widget child) => Padding(padding: const EdgeInsets.only(bottom: 12), child: child);

  /// A card that opens its screen.
  Widget _tile(IconData icon, String title, String detail, Widget page) => _spaced(Card(
        child: ListTile(
          leading: Icon(icon, color: brand),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(detail),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _go(page),
        ),
      ));

  Widget _card(HomeCard card) {
    final store = widget.store;
    switch (card) {
      case HomeCard.tax:
        return _taxCard();
      case HomeCard.month:
        return _monthCard();
      case HomeCard.recent:
        return _recentCard();
      case HomeCard.dues:
        final next = [..._dues]..sort((a, b) => a.date.compareTo(b.date));
        return _tile(
            Icons.event_note_rounded,
            'Bills due',
            next.isEmpty
                ? 'Nothing unpaid'
                : '${next.length} unpaid. Next: ${next.first.title}, '
                    'LKR ${formatCents(next.first.amountCents)} on ${formatDate(next.first.date)}',
            DuesScreen(store: store));
      case HomeCard.unmatched:
        final count = billsToMatch(_all, _skipped, DateTime.now()).length;
        return _tile(Icons.receipt_long_rounded, 'Bills to match',
            count == 0 ? 'Nothing is waiting' : '$count expenses have no bill or reason',
            BillsToMatchScreen(store: store));
      case HomeCard.debts:
        final owed = _accounts.fold<int>(0, (sum, a) => sum + (a['outstanding_cents'] as int));
        return _spaced(Card(
          child: ListTile(
            leading: const Icon(Icons.credit_card_rounded, color: brand),
            title: const Text('Cards and loans', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(owed == 0 ? 'Nothing recorded as owed' : 'Owed: LKR ${formatCents(owed)}'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              await openDebtPlan(context, store);
              if (mounted) await _load();
            },
          ),
        ));
      case HomeCard.goals:
        return _tile(Icons.savings_outlined, 'Freedom goals',
            'Emergency fund and independence target', GoalsScreen(store: store));
      case HomeCard.tips:
        final found = insights(
            _all, [for (final o in _offers) '${o['masked_body']}'], DateTime.now());
        return _tile(Icons.lightbulb_outline_rounded, 'Things to check',
            found.isEmpty ? 'Nothing stands out yet' : found.first.title,
            AdvisorScreen(store: store));
      case HomeCard.offers:
        return _tile(Icons.local_offer_outlined, 'Offers',
            _offers.isEmpty ? 'No offers saved' : '${_offers.length} saved', OffersScreen(store: store));
      case HomeCard.backup:
        return _tile(
            Icons.backup_outlined,
            'Backup',
            _lastBackup == 0
                ? 'No backup file yet'
                : 'Last saved ${DateTime.fromMillisecondsSinceEpoch(_lastBackup).toString().substring(0, 10)}',
            BackupScreen(store: store));
      case HomeCard.bring:
        return _spaced(Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Bring in payments', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(onPressed: _openSms,
                  icon: const Icon(Icons.sms_outlined), label: const Text('SMS')),
                OutlinedButton.icon(onPressed: () => _go(StatementScreen(store: store)),
                  icon: const Icon(Icons.upload_file_outlined), label: const Text('Statement')),
                OutlinedButton.icon(onPressed: () => _go(EmailScreen(store: store)),
                  icon: const Icon(Icons.mail_outline_rounded), label: const Text('Email')),
              ]),
            ]),
          ),
        ));
    }
  }

  /// The main purpose of the app: what goes into the tax return.
  Widget _taxCard() {
    final now = DateTime.now();
    final year = now.month >= 4 ? now.year : now.year - 1;
    final from = '$year-04-01';
    final to = '${year + 1}-03-31';
    var income = 0;
    var expense = 0;
    for (final e in _all) {
      if (e.date.compareTo(from) < 0 || e.date.compareTo(to) > 0) continue;
      if (e.isIncome) { income += e.amountCents; } else { expense += e.amountCents; }
    }
    return _spaced(Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _go(TaxReportingScreen(store: widget.store)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.request_quote_outlined, color: brand),
              const SizedBox(width: 8),
              Expanded(child: Text('Tax year $year/${(year + 1) % 100}',
                style: const TextStyle(fontWeight: FontWeight.w700))),
              const Icon(Icons.chevron_right_rounded),
            ]),
            const SizedBox(height: 10),
            Text('Income recorded: LKR ${formatCents(income)}'),
            Text('Spending recorded: LKR ${formatCents(expense)}'),
            const SizedBox(height: 6),
            const Text('Open the tax report', style: TextStyle(color: brand, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    ));
  }

  Widget _monthCard() {
    var income = 0;
    var expense = 0;
    for (final e in _entries) {
      if (e.isIncome) { income += e.amountCents; } else { expense += e.amountCents; }
    }
    return _spaced(GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (details) {
        final speed = details.primaryVelocity ?? 0;
        if (speed.abs() > 250) _moveMonth(speed < 0 ? 1 : -1);
      },
      child: Column(children: [
        Row(children: [
          Text('Month overview', style: TextStyle(
            color: mutedToneFor(context), fontSize: 13, fontWeight: FontWeight.w700,
          )),
          const Spacer(),
          IconButton(tooltip: 'Previous month',
            onPressed: () => _moveMonth(-1), icon: const Icon(Icons.chevron_left_rounded)),
          Text(_monthLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
          IconButton(tooltip: 'Next month',
            onPressed: () => _moveMonth(1), icon: const Icon(Icons.chevron_right_rounded)),
        ]),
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
              const Text('Income minus expenses', style: TextStyle(
                color: Color(0xFFD6E9ED), fontSize: 13, fontWeight: FontWeight.w500,
              )),
              const SizedBox(height: 8),
              Money(income - expense, size: 32, color: Colors.white),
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
      ]),
    ));
  }

  Widget _recentCard() {
    final entries = _entries;
    if (entries.isEmpty) return const SizedBox.shrink();
    final shown = entries.take(10).toList();
    return _spaced(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('Recent transactions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const Spacer(),
        TextButton(
          onPressed: () => _go(TransactionsScreen(store: widget.store)),
          child: Text('All records (${_all.length})'),
        ),
      ]),
      const SizedBox(height: 6),
      Card(child: Column(children: [
        for (var i = 0; i < shown.length; i++) ...[
          _transactionTile(shown[i]),
          if (i != shown.length - 1)
            const Divider(height: 1, indent: 68, endIndent: 14),
        ],
      ])),
    ]));
  }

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
    final color = positive ? const Color(0xFF2E9E6B) : const Color(0xFFB57A24);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      leading: Container(
        width: 42, height: 42,
        decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(14)),
        child: Icon(positive ? Icons.south_west_rounded : Icons.north_east_rounded, color: color, size: 20),
      ),
      title: Text(e.category, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text([e.date, if (e.note.isNotEmpty) e.note].join('  ·  '),
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(color: mutedToneFor(context), fontSize: 11)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (e.billFile.isNotEmpty)
          Padding(padding: const EdgeInsets.only(right: 5),
            child: Icon(Icons.receipt_long_rounded, size: 17, color: mutedToneFor(context))),
        RowAmount(e),
      ]),
      onTap: () => _openForm(e),
    );
  }

  Widget _emptyState() => _spaced(Card(
    child: Column(children: [
      EmptyState(
        icon: Icons.account_balance_wallet_outlined,
        title: 'Your month starts here',
        message: 'Add your first income or expense, or bring in payments from SMS.',
        action: 'Add your first record',
        onAction: _openForm,
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextButton.icon(onPressed: _openSms, icon: const Icon(Icons.sms_outlined),
          label: const Text('Import from SMS')),
      ),
    ]),
  ));
}
