import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../entry.dart';
import '../store.dart';
import '../security/android_secure_value_store.dart';
import '../security/device_key_vault.dart';
import 'dues_screen.dart';
import 'financial_accounts_screen.dart';
import 'budget_planner_screen.dart';
import 'recurring_bills_screen.dart';
import 'entry_form.dart';
import 'feature_screens.dart';
import 'sms_screen.dart';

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
                      ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [
                          SizedBox(height: 100),
                          Icon(Icons.receipt_long_outlined, size: 42, color: _muted),
                          SizedBox(height: 12),
                          Center(child: Text('No matching transactions')),
                        ])
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                          itemCount: rows.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final e = rows[i];
                            return Card(child: ListTile(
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

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Reports & analytics')),
    body: FutureBuilder<List<Entry>>(
      future: store.all(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: Text('Could not load reports: ${snapshot.error}'));
        final entries = (snapshot.data ?? []).where((e) => !e.deleted).toList();
        final now = DateTime.now();
        final key = '${now.year}-${now.month.toString().padLeft(2, '0')}';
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
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [Color(0xFF123B59), _teal]),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('THIS MONTH', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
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
            const SizedBox(height: 18),
            const Text('Expense breakdown', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)),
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
              style: const TextStyle(color: _muted, fontSize: 12)),
            const SizedBox(height: 6),
            const Text('These reports use transactions saved in this app. They are not bank-verified balances and do not include unrecorded cash, assets or liabilities.',
              style: TextStyle(color: _muted, fontSize: 12, height: 1.45)),
          ],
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
