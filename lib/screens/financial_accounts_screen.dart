import 'package:flutter/material.dart';
import '../entry.dart';
import '../store.dart';

class FinancialAccountsScreen extends StatefulWidget {
  const FinancialAccountsScreen({super.key, required this.store});
  final Store store;
  @override
  State<FinancialAccountsScreen> createState() => _FinancialAccountsScreenState();
}

class _FinancialAccountsScreenState extends State<FinancialAccountsScreen> {
  List<Map<String, Object?>> _accounts = [];
  bool _loading = true;
  String? _error;

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.store.financialAccounts();
      if (mounted) setState(() { _accounts = rows; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'Accounts could not be loaded. Check your storage and try again.'; });
    }
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _add(String type, [Map<String, Object?>? current]) async {
    final result = await showDialog<Map<String, Object?>>(
      context: context, builder: (_) => _AccountDialog(type: type, current: current));
    if (result == null) return;
    try { await widget.store.saveFinancialAccount(result); await _load(); }
    catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save the account. Please try again.'))); }
  }

  Future<void> _archive(String id) async {
    try {
      await widget.store.archiveFinancialAccount(id);
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not archive the account. Please try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Credit cards, loans & leases')),
    body: _loading
      ? const Center(child: CircularProgressIndicator())
      : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.account_balance_outlined, size: 42),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            )
          : _accounts.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.account_balance_wallet_outlined, size: 44),
                        const SizedBox(height: 12),
                        const Text('No financial accounts added yet.',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        const Text('Add a credit card, loan or lease to track balances and payment commitments.',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        const Text('Use the + button to add your first account.',
                            textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                )
              : ListView(padding: const EdgeInsets.all(16), children: [
        for (final a in _accounts) Card(child: ListTile(
          leading: Icon(a['account_type'] == 'creditCard' ? Icons.credit_card : Icons.account_balance),
          title: Text(a['name'] as String),
          subtitle: Text('${a['provider']} • Outstanding LKR ${formatCents(a['outstanding_cents'] as int)}'
            '${a['monthly_payment_cents'] == null ? '' : '\nMonthly payment LKR ${formatCents(a['monthly_payment_cents'] as int)}'}'
            '${a['minimum_payment_cents'] == null ? '' : '\nMinimum payment LKR ${formatCents(a['minimum_payment_cents'] as int)}'}'
            '${a['interest_rate_bps'] == null ? '' : '\nInterest ${(a['interest_rate_bps'] as int) / 100}% a year'}'),
          onTap: () => _add(a['account_type'] as String, a),
          trailing: PopupMenuButton<String>(onSelected: (v) {
              if (v == 'edit') _add(a['account_type'] as String, a);
              if (v == 'archive') _archive(a['id'] as String);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit account')),
              PopupMenuItem(value: 'archive', child: Text('Archive account')),
            ]),
        )),
      ]),
    floatingActionButton: PopupMenuButton<String>(
      tooltip: 'Add financial account',
      icon: const Icon(Icons.add_circle, size: 54),
      onSelected: _add,
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'creditCard', child: Text('Add credit card')),
        PopupMenuItem(value: 'loan', child: Text('Add loan')),
        PopupMenuItem(value: 'lease', child: Text('Add lease')),
      ],
    ),
  );
}

class _AccountDialog extends StatefulWidget {
  const _AccountDialog({required this.type, this.current});
  final String type;
  final Map<String, Object?>? current;
  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  final _name = TextEditingController();
  final _provider = TextEditingController();
  final _original = TextEditingController();
  final _outstanding = TextEditingController();
  final _limit = TextEditingController();
  final _monthly = TextEditingController();
  final _rate = TextEditingController();
  final _statementDay = TextEditingController(text: '20');
  final _dueDay = TextEditingController(text: '10');
  DateTime _start = DateTime.now();
  final _minimum = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    final a = widget.current;
    if (a == null) return;
    String money(String key) => a[key] == null ? '' : formatCents(a[key] as int);
    _name.text = a['name'] as String;
    _provider.text = (a['provider'] as String?) ?? '';
    _original.text = money('original_amount_cents');
    _outstanding.text = money('outstanding_cents');
    _limit.text = money('credit_limit_cents');
    _monthly.text = money('monthly_payment_cents');
    _minimum.text = money('minimum_payment_cents');
    final bps = a['interest_rate_bps'] as int?;
    _rate.text = bps == null ? '' : '${bps / 100}';
    _statementDay.text = '${a['statement_day'] ?? 20}';
    _dueDay.text = '${a['due_day'] ?? 10}';
    _start = DateTime.parse(a['start_date'] as String);
  }

  @override
  void dispose() {
    _minimum.dispose();
    for (final c in [_name,_provider,_original,_outstanding,_limit,_monthly,_rate,_statementDay,_dueDay]) { c.dispose(); }
    super.dispose();
  }

  void _save() {
    final original = parseCents(widget.type == 'creditCard' ? _limit.text : _original.text);
    final outstanding = parseCents(_outstanding.text);
    final limit = widget.type == 'creditCard' ? parseCents(_limit.text) : null;
    final monthly = _monthly.text.trim().isEmpty ? null : parseCents(_monthly.text);
    final rate = _rate.text.trim().isEmpty ? null : double.tryParse(_rate.text);
    final minimum = _minimum.text.trim().isEmpty ? null : parseCents(_minimum.text);
    final statement = int.tryParse(_statementDay.text);
    final due = int.tryParse(_dueDay.text);
    if (_name.text.trim().isEmpty || original == null || outstanding == null ||
        (widget.type != 'creditCard' && outstanding > original) || (widget.type == 'creditCard' &&
        (limit == null || statement == null || statement < 1 || statement > 31 || due == null || due < 1 || due > 31)) ||
        (_monthly.text.trim().isNotEmpty && monthly == null) ||
        (_minimum.text.trim().isNotEmpty && minimum == null) || (rate != null && rate < 0)) {
      setState(() => _error = 'Check the account name, amounts, credit limit and dates.');
      return;
    }
    Navigator.pop(context, {
      'id': widget.current?['id'] ?? newId(), 'account_type': widget.type, 'name': _name.text.trim(),
      'provider': _provider.text.trim(), 'original_amount_cents': original,
      'outstanding_cents': outstanding, 'credit_limit_cents': limit,
      'monthly_payment_cents': monthly, 'interest_rate_bps': rate == null ? null : (rate * 100).round(),
      'statement_day': widget.type == 'creditCard' ? statement : null,
      'due_day': widget.type == 'creditCard' ? due : null,
      'minimum_payment_cents': widget.type == 'creditCard' ? minimum : null,
      'start_date': formatDate(_start), 'end_date': widget.current?['end_date'], 'active': 1,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.type == 'creditCard';
    return AlertDialog(
      title: Text('${widget.current == null ? 'Add' : 'Edit'} ${card ? 'credit card' : widget.type}'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Account name')),
        TextField(controller: _provider, decoration: const InputDecoration(labelText: 'Bank / finance company')),
        if (!card) TextField(controller: _original, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Original loan amount (LKR)')),
        TextField(controller: _outstanding, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Current outstanding (LKR)')),
        if (card) TextField(controller: _limit, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Credit limit (LKR)')),
        if (!card) TextField(controller: _monthly, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Monthly instalment (LKR)')),
        if (card) TextField(controller: _minimum, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Minimum payment from the statement (LKR)')),
        TextField(controller: _rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Annual interest rate % (optional)')),
        if (card) ...[
          TextField(controller: _statementDay, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Statement day (1–31)')),
          TextField(controller: _dueDay, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Payment due day (1–31)')),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
