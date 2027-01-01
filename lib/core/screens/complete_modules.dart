import 'package:flutter/material.dart';

import '../design.dart';
import '../../records/models/entry.dart';
import '../../debt/debt_payoff/debt_payoff.dart';
import '../../debt/screens/debt_payoff_screen.dart';
import '../../tax/screens/tax_reporting_screen.dart';
import '../store.dart';
import 'backup_screen.dart';
import '../../bills/screens/bills_screen.dart';
import '../../bills/screens/dues_screen.dart';
import '../../inbox/screens/email_screen.dart';
import '../../debt/screens/financial_accounts_screen.dart';
import '../../advisor/screens/goals_screen.dart';
import '../../advisor/screens/offers_screen.dart';
import '../../records/screens/entry_form.dart';
import 'feature_screens.dart';
import '../lock.dart';
import 'legal_screens.dart';
import '../../inbox/screens/statement_screen.dart';

const _teal = Color(0xFF087F8C);

String _money(int cents) => 'LKR ${formatCents(cents)}';

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key, required this.store});
  final Store store;

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  List<Entry> _entries = [];
  bool _loading = true;
  String _filter = 'All';
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final rows = await widget.store.all();
      if (!mounted) return;
      setState(() {
        _entries = rows.where((e) => !e.deleted).toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load transactions: $e')),
        );
      }
    }
  }

  Future<void> _edit(Entry entry) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EntryForm(store: widget.store, entry: entry),
    ));
    if (mounted) _load();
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
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _entries.where((e) {
      final typeOk = _filter == 'All' || (_filter == 'Income' ? e.isIncome : !e.isIncome);
      final q = _query.toLowerCase();
      final queryOk = q.isEmpty || e.category.toLowerCase().contains(q) ||
          e.note.toLowerCase().contains(q) || e.date.contains(q);
      return typeOk && queryOk;
    }).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Transactions')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => EntryForm(store: widget.store),
          ));
          if (mounted) _load();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add record'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            onChanged: (v) => setState(() => _query = v.trim()),
            decoration: const InputDecoration(
              labelText: 'Search',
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
            onSelectionChanged: (v) => setState(() => _filter = v.first),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: rows.isEmpty
                      ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                          EmptyState(
                            icon: Icons.receipt_long_outlined,
                            title: _entries.isEmpty ? 'No records yet' : 'Nothing matches',
                            message: _entries.isEmpty
                                ? 'Every income and expense you save is listed here.'
                                : 'Try another word, or choose All.',
                            action: _entries.isEmpty ? 'Add your first record' : null,
                            onAction: () async {
                              await Navigator.of(context).push(MaterialPageRoute(
                                  builder: (_) => EntryForm(store: widget.store)));
                              if (mounted) _load();
                            },
                          ),
                        ])
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final e = rows[i];
                            return Card(child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: e.isIncome ? const Color(0x1F2E9E6B) : const Color(0x1FB57A24),
                                child: Icon(e.isIncome ? Icons.south_west_rounded : Icons.north_east_rounded,
                                  color: e.isIncome ? const Color(0xFF2E9E6B) : const Color(0xFFB57A24)),
                              ),
                              title: Text(e.category, style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text('${e.date}${e.note.isEmpty ? '' : ' · ${e.note}'}',
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                                RowAmount(e),
                                PopupMenuButton<String>(
                                  tooltip: 'Record options',
                                  onSelected: (v) => v == 'edit' ? _edit(e) : _delete(e),
                                  itemBuilder: (context) => [
                                    const PopupMenuItem(value: 'edit', child: Text('Edit record')),
                                    const PopupMenuDivider(),
                                    PopupMenuItem(value: 'delete', child: Text('Delete record',
                                        style: TextStyle(color: Theme.of(context).colorScheme.error))),
                                  ],
                                ),
                              ]),
                              isThreeLine: e.note.isNotEmpty,
                              titleAlignment: ListTileTitleAlignment.center,
                              dense: false,
                              onTap: () => _edit(e),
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
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late Future<List<Entry>> _all = widget.store.all();

  void _move(int step) => setState(() {
        _month = DateTime(_month.year, _month.month + step);
        _all = widget.store.all();
      });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Reports & analytics')),
    body: FutureBuilder<List<Entry>>(
      future: _all,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: Text('Could not load reports: ${snapshot.error}'));
        final entries = (snapshot.data ?? []).where((e) => !e.deleted).toList();
        final now = DateTime.now();
        final current = _month.year == now.year && _month.month == now.month;
        final key = formatDate(_month).substring(0, 7);
        final before = formatDate(DateTime(_month.year, _month.month - 1)).substring(0, 7);
        var earlierIncome = 0;
        var earlierExpenses = 0;
        for (final e in entries.where((e) => e.date.startsWith(before))) {
          if (e.isIncome) {
            earlierIncome += e.amountCents;
          } else {
            earlierExpenses += e.amountCents;
          }
        }
        String change(int cents) => '${cents > 0 ? '+' : cents < 0 ? '-' : ''}${_money(cents.abs())}';
        final monthRows = entries.where((e) => e.date.startsWith(key)).toList();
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
        final sorted = categories.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        final maxValue = sorted.isEmpty ? 1 : sorted.first.value;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragEnd: (details) {
            final speed = details.primaryVelocity ?? 0;
            if (speed.abs() > 250) _move(speed < 0 ? 1 : -1);
          },
          child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(children: [
              IconButton(tooltip: 'Previous month', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left_rounded)),
              Expanded(child: Text(key, textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w800))),
              IconButton(tooltip: 'Next month', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right_rounded)),
            ]),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF123B59), _teal]),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(current ? 'This month' : 'Month $key', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w500)),
                const SizedBox(height: 8),
                Money(income - expenses, size: 32, color: Colors.white),
                const Text('Recorded net cash flow', style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: _ReportMetric(label: 'Income', amount: income, color: const Color(0xFFB7F0D1))),
                  Expanded(child: _ReportMetric(label: 'Expenses', amount: expenses, color: const Color(0xFFFFD0D0))),
                ]),
              ]),
            ),
            const SizedBox(height: 8),
            Card(child: ListTile(
              title: Text('Compared with $before'),
              subtitle: Text(earlierIncome == 0 && earlierExpenses == 0
                  ? 'No records for that month.'
                  : 'Income ${change(income - earlierIncome)}, spending ${change(expenses - earlierExpenses)}'),
            )),
            const SizedBox(height: 18),
            const Text('Expense breakdown', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            if (sorted.isEmpty)
              const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('No expenses recorded for this month.')))
            else
              Card(child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(children: [
                  for (final item in sorted) Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(item.key, style: const TextStyle(fontWeight: FontWeight.w700))),
                        Text(_money(item.value), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                      const SizedBox(height: 7),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: item.value / maxValue,
                          minHeight: 9,
                          backgroundColor: const Color(0x1F6B7C93),
                        ),
                      ),
                    ]),
                  ),
                ]),
              )),
            const SizedBox(height: 16),
            Text('Data coverage: ${monthRows.length} records this month, ${entries.length} active records overall.',
              style: const TextStyle(color: mutedToneFor(context), fontSize: 12)),
            const SizedBox(height: 6),
            const Text('These reports use transactions saved in this app. They are not bank-verified balances and do not include unrecorded cash, assets or liabilities.',
              style: TextStyle(color: mutedToneFor(context), fontSize: 12, height: 1.45)),
          ],
        ));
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
        const SectionTitle('Bills and debts'),
        _MoreTile(icon: Icons.event_note_rounded, title: 'Bills & due dates', detail: 'Upcoming bills, card payments and reminders',
          onTap: () => _open(context, DuesScreen(store: store))),
        _MoreTile(icon: Icons.credit_card_rounded, title: 'Credit cards, loans & leases', detail: 'Outstanding balances and monthly commitments',
          onTap: () => _open(context, FinancialAccountsScreen(store: store))),
        _MoreTile(icon: Icons.trending_down_rounded, title: 'Debt payoff plan', detail: 'What to pay each month, using your saved cards and loans',
          onTap: () => openDebtPlan(context, store)),
        const SectionTitle('Tax and records'),
        _MoreTile(icon: Icons.request_quote_outlined, title: 'Tax report', detail: 'Estimate from your records. Check before filing.',
          onTap: () => _open(context, TaxReportingScreen(store: store))),
        _MoreTile(icon: Icons.receipt_long_rounded, title: 'Bills to match', detail: 'Add a bill photo or a reason to each expense',
          onTap: () => _open(context, BillsToMatchScreen(store: store))),
        const SectionTitle('Bring in payments'),
        _MoreTile(icon: Icons.compare_arrows_rounded, title: 'Bank statements', detail: 'Import a PDF and match it with your records',
          onTap: () => _open(context, StatementScreen(store: store))),
        _MoreTile(icon: Icons.mail_outline_rounded, title: 'Email receipts', detail: 'Import a finance email file or paste a receipt manually',
          onTap: () => _open(context, EmailScreen(store: store))),
        _MoreTile(icon: Icons.local_offer_outlined, title: 'Offers & promotions', detail: 'Review saved promotional messages separately from transactions',
          onTap: () => _open(context, OffersScreen(store: store))),
        const SectionTitle('Planning'),
        _MoreTile(icon: Icons.lightbulb_outline_rounded, title: 'Spending observations', detail: 'Simple totals from your records. No AI yet.',
          onTap: () => _open(context, AdvisorScreen(store: store))),
        _MoreTile(icon: Icons.flag_rounded, title: 'Financial freedom', detail: 'Savings rate and long-term milestones',
          onTap: () => _open(context, FreedomScreen(store: store))),
        _MoreTile(icon: Icons.savings_outlined, title: 'Freedom goals', detail: 'Emergency fund and independence target',
          onTap: () => _open(context, GoalsScreen(store: store))),
        const SectionTitle('App'),
        _MoreTile(icon: Icons.backup_outlined, title: 'Backup and export', detail: 'Save, restore or copy your records',
          onTap: () => _open(context, BackupScreen(store: store))),
        _MoreTile(icon: Icons.settings_rounded, title: 'Settings & security', detail: 'Data handling, backup status and feature readiness',
          onTap: () => _open(context, SettingsScreen(store: store))),
        const SectionTitle('Legal information'),
        _MoreTile(icon: Icons.privacy_tip_outlined, title: 'Privacy policy', detail: 'What information the app handles and how it is stored',
          onTap: () => _open(context, const PrivacyPolicyScreen())),
        _MoreTile(icon: Icons.description_outlined, title: 'Terms and conditions', detail: 'Permitted use, limitations and user responsibilities',
          onTap: () => _open(context, const TermsScreen())),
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
      leading: Container(width: 42, height: 42, decoration: BoxDecoration(color: const Color(0x1F087F8C), borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: _teal)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(detail),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
  );
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings & security')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: const [
        AppLockSwitch(),
        _SettingsSection(title: 'Storage & privacy', items: [
          _SettingsItem(icon: Icons.phone_android_rounded, title: 'Local-first storage',
            detail: 'Your current records are stored on this phone. Cloud backup and multi-device sync are not connected.'),
          _SettingsItem(icon: Icons.lock_outline_rounded, title: 'Encryption status',
            detail: 'The records database is encrypted with a key kept by this phone. Bill photos, settings files, messages waiting for review and backup files are not encrypted. Android cloud backup of this app is off.'),
          _SettingsItem(icon: Icons.backup_outlined, title: 'Backup and restore',
            detail: 'On Home, open the menu and save a backup file, for example to Google Drive. The exported backup contains financial records and related files. It is not encrypted. Store it only in a destination you trust. Statement passwords are not included.'),
        ]),
        SizedBox(height: 18),
        _SettingsSection(title: 'Automation & integrations', items: [
          _SettingsItem(icon: Icons.sms_outlined, title: 'SMS permissions',
            detail: 'Off unless you turn it on in SMS import. Once a week, messages that mention an amount are copied for your review, with long numbers hidden. OTP messages are skipped. Nothing is added by itself. Android may delay the run.'),
          _SettingsItem(icon: Icons.cloud_outlined, title: 'Cloud and email',
            detail: 'The app cannot use the internet. Email is not connected to Gmail or another mailbox. You can manually import a finance email file or paste selected receipt text. The app does not connect to cloud accounts.'),
          _SettingsItem(icon: Icons.auto_awesome_outlined, title: 'AI assistant',
            detail: 'Current observations are calculated locally from saved records. No external AI service is connected.'),
        ]),
        SizedBox(height: 18),
        Text('Testing build', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        SizedBox(height: 6),
        Text('Development build. Some stored files and exported backups are not encrypted. Keep sensitive backups private and verify important totals against original statements.',
          style: TextStyle(color: mutedToneFor(context), height: 1.45)),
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
    Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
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

/// Saved cards and loans that still have money owing. A missing rate or payment
/// stays empty, so the plan asks for it instead of assuming zero.
/// Opens the plan with the cards and loans the user has saved.
Future<void> openDebtPlan(BuildContext context, Store store) async {
  final debts = debtsFromAccounts(await store.financialAccounts());
  if (!context.mounted) return;
  if (debts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Add a card or loan with an amount owed first.')));
  }
  await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => debts.isEmpty
          ? FinancialAccountsScreen(store: store)
          : DebtPayoffScreen(debts: debts, onConfirmDebts: (_) {})));
}

List<PayoffDebt> debtsFromAccounts(List<Map<String, Object?>> rows) => [
      for (final row in rows)
        if ((row['outstanding_cents'] as int) > 0)
          _debtFromAccount(row),
    ];

PayoffDebt _debtFromAccount(Map<String, Object?> row) {
  final kind = switch (row['account_type']) {
    'creditCard' => DebtKind.creditCard,
    'lease' => DebtKind.lease,
    _ => DebtKind.loan,
  };
  final card = kind == DebtKind.creditCard;
  return PayoffDebt(
    id: row['id'] as String,
    name: row['name'] as String,
    kind: kind,
    balanceCents: row['outstanding_cents'] as int,
    annualRateBps: row['interest_rate_bps'] as int?,
    minimumPaymentCents: card ? row['minimum_payment_cents'] as int? : null,
    fixedPaymentCents: card ? null : row['monthly_payment_cents'] as int?,
    dueDay: row['due_day'] as int?,
  );
}
