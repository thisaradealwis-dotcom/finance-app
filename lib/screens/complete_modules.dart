import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/interaction.dart';

import 'financial_advisor_screen.dart';
import 'family_sharing_setup_screen.dart';

import '../features/bill_intelligence/bill_capture_screen.dart';
import '../features/bill_intelligence/bill_expense_details_screen.dart';
import '../features/bill_intelligence/bill_expense_save_screen.dart';
import '../features/bill_intelligence/tesseract_bill_ocr_engine.dart';

import '../entry.dart';
import '../features/debt_payoff/debt_payoff.dart';
import '../features/debt_payoff/debt_payoff_screen.dart';
import '../store.dart';
import '../theme_controller.dart';
import 'bills_screen.dart';
import 'dues_screen.dart';
import 'email_screen.dart';
import 'financial_accounts_screen.dart';
import 'entry_form.dart';
import 'feature_screens.dart';
import 'sms_screen.dart';
import '../lock.dart';
import 'statement_screen.dart';
import '../features/tax_reporting/tax_reporting_screen.dart';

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
  bool _hasLoaded = false;
  final Set<String> _mutatingIds = {};
  String _filter = 'All';
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_hasLoaded) setState(() => _loading = true);
    try {
      final rows = await widget.store.all();
      if (!mounted) return;
      setState(() {
        _entries = rows.where((e) => !e.deleted && !_mutatingIds.contains(e.id)).toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        _hasLoaded = true;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not refresh transactions. Previously loaded records remain visible.')),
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

  Future<void> _viewBill(Entry entry) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BillExpenseDetailsScreen(
        store: widget.store,
        entry: entry,
      ),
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
    if (yes != true || _mutatingIds.contains(entry.id)) return;
    final originalIndex = _entries.indexWhere((row) => row.id == entry.id);
    setState(() {
      _mutatingIds.add(entry.id);
      // Optimistically remove the row; restore it at its original position if
      // the encrypted database operation fails.
      _entries.removeWhere((row) => row.id == entry.id);
    });
    try {
      await widget.store.delete(entry.id);
      if (!mounted) return;
      setState(() => _mutatingIds.remove(entry.id));
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Transaction deleted.')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _mutatingIds.remove(entry.id);
        if (originalIndex >= 0 && !_entries.any((row) => row.id == entry.id)) {
          final index = originalIndex.clamp(0, _entries.length).toInt();
          _entries.insert(index, entry);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Delete failed. The transaction has been restored. Try again.')),
      );
    }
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
          child: _loading && !_hasLoaded
              ? ListView(padding: const EdgeInsets.all(16), children: const [
                  FinanceSkeleton(height: 52), SizedBox(height: 10),
                  FinanceSkeleton(height: 76), SizedBox(height: 8),
                  FinanceSkeleton(height: 76), SizedBox(height: 8),
                  FinanceSkeleton(height: 76), SizedBox(height: 8),
                  FinanceSkeleton(height: 76),
                ])
              : RefreshIndicator(
                  onRefresh: _load,
                  child: rows.isEmpty
                      ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                          const SizedBox(height: 100),
                          Icon(Icons.receipt_long_outlined, size: 42, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          SizedBox(height: 12),
                          Center(child: Text('No matching transactions')),
                        ])
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final e = rows[i];
                            return PressableSurface(
                              onPressed: () => e.billFile.isNotEmpty ? _viewBill(e) : _edit(e),
                              haptic: true,
                              borderRadius: BorderRadius.circular(20),
                              child: Card(child: ListTile(
                                minVerticalPadding: 10,
                                leading: CircleAvatar(
                                  backgroundColor: e.isIncome ? const Color(0xFFE6F4ED) : const Color(0xFFFFEEEE),
                                  child: Icon(e.isIncome ? Icons.south_west_rounded : Icons.north_east_rounded,
                                    color: e.isIncome ? const Color(0xFF16845B) : const Color(0xFFC45151)),
                                ),
                                title: Text(e.category, style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Text('${e.date}${e.note.isEmpty ? '' : ' · ${e.note}'}',
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                                trailing: PopupMenuButton<String>(
                                  onSelected: (v) => v == 'edit' ? _edit(e) : _delete(e),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                                  ],
                                ),
                                isThreeLine: e.note.isNotEmpty,
                                titleAlignment: ListTileTitleAlignment.center,
                                dense: false,
                              )),
                            );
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
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FinanceSkeleton(height: 44),
              SizedBox(height: 12),
              FinanceSkeleton(height: 150),
              SizedBox(height: 12),
              FinanceSkeleton(height: 92),
              SizedBox(height: 8),
              FinanceSkeleton(height: 92),
            ],
          );
        }
        if (snapshot.hasError && !snapshot.hasData) {
          return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Reports could not be refreshed. Your saved records are unchanged.'),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => setState(() => _all = widget.store.all()),
                child: const Text('Try again'),
              ),
            ]),
          ));
        }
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
                style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface))),
              IconButton(tooltip: 'Next month', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right_rounded)),
            ]),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF123B59), _teal]),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(current ? 'THIS MONTH' : 'MONTH $key', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                const SizedBox(height: 8),
                Text(_money(income - expenses), style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800)),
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
            Text('Expense breakdown', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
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
                          backgroundColor: const Color(0xFFEAF0F4),
                        ),
                      ),
                    ]),
                  ),
                ]),
              )),
            const SizedBox(height: 16),
            Text('Data coverage: ${monthRows.length} records this month, ${entries.length} active records overall.',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
            const SizedBox(height: 6),
            Text('These reports use transactions saved in this app. They are not bank-verified balances and do not include unrecorded cash, assets or liabilities.',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12, height: 1.45)),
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

  /// Opens the plan using the cards and loans the user has saved.
  Future<void> _openDebtPlan(BuildContext context) async {
    final rows = await store.financialAccounts();
    final debts = debtsFromAccounts(rows);
    if (!context.mounted) return;
    if (debts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Add a card or loan with an amount owed first.'),
      ));
      _open(context, FinancialAccountsScreen(store: store));
      return;
    }
    _open(context, DebtPayoffScreen(debts: debts, onConfirmDebts: (_) {}));
  }

  void _scanBill(BuildContext context) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BillCaptureScreen(
        keepPhoto: store.keepBill,
        readPhotoBytes: store.readBillBytes,
        deletePhoto: store.removeBill,
        ocrEngine: TesseractBillOcrEngine(),
        onConfirm: (result) => _saveBill(context, result),
      ),
    ));
  }

  Future<bool> _saveBill(
    BuildContext context,
    BillIntelligenceResult result,
  ) async {
    final saved = await Navigator.of(context).push<Entry>(
      MaterialPageRoute(
        builder: (_) => BillExpenseSaveScreen(
          result: result,
          saveBillExpense: store.saveBillExpense,
        ),
      ),
    );
    if (saved != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Verified bill expense saved.')),
      );
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('More')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Manage your financial life', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
        const SizedBox(height: 6),
        Text('Bills, long-term planning, statement matching and app controls.', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 16),
        _MoreTile(icon: Icons.document_scanner_outlined, title: 'Scan a bill', detail: 'Capture a photo, extract item lines and verify the total',
          onTap: () => _scanBill(context)),
        _MoreTile(icon: Icons.credit_card_rounded, title: 'Credit cards, loans & leases', detail: 'Outstanding balances and monthly commitments',
          onTap: () => _open(context, FinancialAccountsScreen(store: store))),
        _MoreTile(icon: Icons.trending_down_rounded, title: 'Debt payoff plan', detail: 'What to pay each month, using your saved cards and loans',
          onTap: () => _openDebtPlan(context)),
        _MoreTile(icon: Icons.receipt_long_rounded, title: 'Bills to match', detail: 'Attach bill photos to existing expenses or mark no-bill items',
          onTap: () => _open(context, BillsToMatchScreen(store: store))),
        _MoreTile(icon: Icons.event_note_rounded, title: 'Bills & due dates', detail: 'Upcoming bills, card payments and reminders',
          onTap: () => _open(context, DuesScreen(store: store))),
        _MoreTile(icon: Icons.request_quote_outlined, title: 'Tax report', detail: 'Estimate Sri Lankan income tax from reviewed records',
          onTap: () => _open(context, TaxReportingScreen(store: store))),
        _MoreTile(icon: Icons.flag_rounded, title: 'Financial freedom', detail: 'Savings rate and long-term milestones',
          onTap: () => _open(context, FreedomScreen(store: store))),
        _MoreTile(icon: Icons.lightbulb_outline_rounded, title: 'Spending observations', detail: 'Offline trends, recurring payments, unusual spending and debt insights.',
          onTap: () => _open(context, FinancialAdvisorScreen(store: store))),
        _MoreTile(icon: Icons.local_offer_outlined, title: 'Offers & promotions', detail: 'Review saved promotional messages separately from transactions',
          onTap: () => _open(context, SmsScreen(store: store))),
        _MoreTile(icon: Icons.compare_arrows_rounded, title: 'Bank statements', detail: 'Import a PDF and match it with your records',
          onTap: () => _open(context, StatementScreen(store: store))),
        _MoreTile(icon: Icons.mail_outline_rounded, title: 'Email bills & receipts', detail: 'Review imported emails and approve each record as income or expense',
          onTap: () => _open(context, EmailScreen(store: store))),
        _MoreTile(icon: Icons.family_restroom_rounded, title: 'Backup & family transfer', detail: 'Create or restore encrypted backups and exchange them between trusted devices',
          onTap: () => _open(context, FamilySharingSetupScreen(store: store))),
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: PressableSurface(
      onPressed: onTap,
      haptic: true,
      borderRadius: BorderRadius.circular(20),
      semanticLabel: '$title. $detail',
      child: Card(
        child: ListTile(
          minVerticalPadding: 12,
          leading: Container(width: 44, height: 44,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: Theme.of(context).colorScheme.onSecondaryContainer)),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(detail),
          trailing: const Icon(Icons.chevron_right_rounded),
          minLeadingWidth: 44,
        ),
      ),
    ),
  );
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.store});
  final Store store;

  Future<void> _changeTheme(BuildContext context, ThemeMode mode) async {
    try {
      await AppThemeController.setMode(store, mode);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the appearance preference.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings & security')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Appearance', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
        const SizedBox(height: 8),
        Card(
          child: ValueListenableBuilder<ThemeMode>(
            valueListenable: AppThemeController.mode,
            builder: (context, selected, _) => Column(
              children: [
                RadioListTile<ThemeMode>(
                  value: ThemeMode.system,
                  groupValue: selected,
                  title: const Text('Use device setting'),
                  subtitle: const Text('Follow your Android light or dark theme'),
                  onChanged: (value) { if (value != null) _changeTheme(context, value); },
                ),
                RadioListTile<ThemeMode>(
                  value: ThemeMode.light,
                  groupValue: selected,
                  title: const Text('Light'),
                  secondary: const Icon(Icons.light_mode_outlined),
                  onChanged: (value) { if (value != null) _changeTheme(context, value); },
                ),
                RadioListTile<ThemeMode>(
                  value: ThemeMode.dark,
                  groupValue: selected,
                  title: const Text('Dark'),
                  secondary: const Icon(Icons.dark_mode_outlined),
                  onChanged: (value) { if (value != null) _changeTheme(context, value); },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        const AppLockSwitch(),
        _SettingsSection(title: 'Storage & privacy', items: [
          _SettingsItem(icon: Icons.phone_android_rounded, title: 'Local-first storage',
            detail: 'Your current records are stored on this phone. Encrypted backup export/import is available. Automatic cloud backup and live multi-device sync are not connected.'),
          _SettingsItem(icon: Icons.lock_outline_rounded, title: 'Encryption status',
            detail: 'Financial records and bill photos are encrypted on this device. App access uses your phone credential. Keep your recovery passphrase safe; it is required to restore an encrypted backup.'),
          _SettingsItem(icon: Icons.backup_outlined, title: 'Backup and restore',
            detail: 'Save an encrypted backup file to a location you choose, including Google Drive. It includes financial records, bill photos, SMS sender rules, templates, audit history and offers. Pending SMS messages, scan schedule/checkpoints and device-specific app settings are not included.'),
        ]),
        const SizedBox(height: 18),
        _SettingsSection(title: 'Automation & integrations', items: [
          _SettingsItem(icon: Icons.sms_outlined, title: 'SMS permissions',
            detail: 'SMS import is user-initiated and requires permission. Eligible messages are screened and shown for your review; OTPs and sensitive number sequences are excluded. Background automatic scanning is currently disabled. Nothing is saved without your confirmation.'),
          _SettingsItem(icon: Icons.cloud_outlined, title: 'Cloud and email',
            detail: 'No direct Google account connection or automatic cloud sync is active. You can manually import an email export created by your Google Apps Script, or share/paste a receipt. Drive exports are not end-to-end encrypted; do not share them.'),
          _SettingsItem(icon: Icons.auto_awesome_outlined, title: 'AI assistant',
            detail: 'Current observations are calculated locally from saved records. No external AI service is connected.'),
        ]),
        const SizedBox(height: 18),
        Text('Testing build', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
        const SizedBox(height: 6),
        Text('This is a development build. Keep a backup, and check important totals against your bank.',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.45)),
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
    Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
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


/// Saved cards and loans that still have money owing. Missing rates or payments
/// remain unknown so the payoff planner requests them instead of assuming zero.
List<PayoffDebt> debtsFromAccounts(List<Map<String, Object?>> rows) => [
      for (final row in rows)
        if ((row['outstanding_cents'] as int? ?? 0) > 0) _debtFromAccount(row),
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
