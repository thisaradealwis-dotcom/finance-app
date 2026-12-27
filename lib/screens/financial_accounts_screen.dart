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

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final rows = await widget.store.financialAccounts();
      if (mounted) setState(() { _accounts = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load accounts: $e')));
    }
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _add(String type) async {
    final result = await showDialog<Map<String, Object?>>(
      context: context, builder: (_) => _AccountDialog(type: type));
    if (result == null) return;
    try { await widget.store.saveFinancialAccount(result); await _load(); }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save account: $e'))); }
  }

  Future<void> _archive(String id) async {
    await widget.store.archiveFinancialAccount(id);
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Credit cards, loans & leases')),
    body: _loading ? const Center(child: CircularProgressIndicator()) :
      _accounts.isEmpty ? const Center(child: Text('No financial accounts added yet.')) :
      ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Total outstanding debt'),
            const SizedBox(height: 4),
            Text('LKR ${formatCents(_accounts.fold<int>(0, (sum, a) => sum + (a['outstanding_cents'] as int)))}',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('Monthly commitments: LKR ${formatCents(_accounts.fold<int>(0, (sum, a) => sum + ((a['monthly_payment_cents'] as int?) ?? 0)))}'),
          ],
        ))),
        for (final a in _accounts) Card(child: ListTile(
          leading: Icon(a['account_type'] == 'creditCard' ? Icons.credit_card : Icons.account_balance),
          title: Text(a['name'] as String),
          subtitle: Text('${a['provider']} • Outstanding LKR ${formatCents(a['outstanding_cents'] as int)}'
            '${a['monthly_payment_cents'] == null ? '' : '\nMonthly payment LKR ${formatCents(a['monthly_payment_cents'] as int)}'}'
            '\nTap to record a payment and view history'),
          isThreeLine: true,
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => FinancialAccountDetailsScreen(store: widget.store, account: a),
            ));
            if (mounted) _load();
          },
          trailing: PopupMenuButton<String>(onSelected: (v) { if (v == 'archive') _archive(a['id'] as String); },
            itemBuilder: (_) => const [PopupMenuItem(value: 'archive', child: Text('Archive account'))]),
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
  const _AccountDialog({required this.type});
  final String type;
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
  String? _error;

  @override
  void dispose() {
    for (final c in [_name,_provider,_original,_outstanding,_limit,_monthly,_rate,_statementDay,_dueDay]) { c.dispose(); }
    super.dispose();
  }

  void _save() {
    final original = parseCents(_original.text);
    final outstanding = parseCents(_outstanding.text);
    final limit = widget.type == 'creditCard' ? parseCents(_limit.text) : null;
    final monthly = _monthly.text.trim().isEmpty ? null : parseCents(_monthly.text);
    final rate = _rate.text.trim().isEmpty ? null : double.tryParse(_rate.text);
    final statement = int.tryParse(_statementDay.text);
    final due = int.tryParse(_dueDay.text);
    if (_name.text.trim().isEmpty || original == null || outstanding == null ||
        (widget.type != 'creditCard' && outstanding > original) || (widget.type == 'creditCard' &&
        (limit == null || limit < outstanding || statement == null || statement < 1 || statement > 31 || due == null || due < 1 || due > 31)) ||
        (_monthly.text.trim().isNotEmpty && monthly == null) || (rate != null && rate < 0)) {
      setState(() => _error = 'Check the account name, amounts, credit limit and dates.');
      return;
    }
    Navigator.pop(context, {
      'id': newId(), 'account_type': widget.type, 'name': _name.text.trim(),
      'provider': _provider.text.trim(), 'original_amount_cents': original,
      'outstanding_cents': outstanding, 'credit_limit_cents': limit,
      'monthly_payment_cents': monthly, 'interest_rate_bps': rate == null ? null : (rate * 100).round(),
      'statement_day': widget.type == 'creditCard' ? statement : null,
      'due_day': widget.type == 'creditCard' ? due : null,
      'start_date': formatDate(_start), 'end_date': null, 'active': 1,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.type == 'creditCard';
    return AlertDialog(
      title: Text(card ? 'Add credit card' : widget.type == 'loan' ? 'Add loan' : 'Add lease'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Account name')),
        TextField(controller: _provider, decoration: const InputDecoration(labelText: 'Bank / finance company')),
        TextField(controller: _original, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: card ? 'Starting balance (LKR)' : 'Original loan amount (LKR)')),
        TextField(controller: _outstanding, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Current outstanding (LKR)')),
        if (card) TextField(controller: _limit, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Credit limit (LKR)')),
        if (!card) TextField(controller: _monthly, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Monthly instalment (LKR)')),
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


class FinancialAccountDetailsScreen extends StatefulWidget {
  const FinancialAccountDetailsScreen({super.key, required this.store, required this.account});
  final Store store;
  final Map<String, Object?> account;

  @override
  State<FinancialAccountDetailsScreen> createState() => _FinancialAccountDetailsScreenState();
}

class _FinancialAccountDetailsScreenState extends State<FinancialAccountDetailsScreen> {
  List<Map<String, Object?>> _payments = [];
  bool _loading = true;

  Future<void> _load() async {
    final rows = await widget.store.accountPayments(widget.account['id'] as String);
    if (mounted) setState(() { _payments = rows; _loading = false; });
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _recordPayment() async {
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _AccountPaymentDialog(
        accountId: widget.account['id'] as String,
        outstanding: widget.account['outstanding_cents'] as int,
      ),
    );
    if (result == null) return;
    try {
      final inserted = await widget.store.recordAccountPayment(result);
      if (!mounted) return;
      if (!inserted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This payment was already recorded.')));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment recorded and outstanding balance updated.')));
        Navigator.pop(context);
        return;
      }
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Payment was not recorded: $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final outstanding = widget.account['outstanding_cents'] as int;
    return Scaffold(
      appBar: AppBar(title: Text(widget.account['name'] as String)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: outstanding <= 0 ? null : _recordPayment,
        icon: const Icon(Icons.payments_outlined),
        label: const Text('Record payment'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: [
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Current outstanding', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            Text('LKR ${formatCents(outstanding)}',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
            Text('${widget.account['provider']} • ${widget.account['account_type']}'),
          ],
        ))),
        const SizedBox(height: 16),
        Text('Payment history', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (_loading) const Center(child: CircularProgressIndicator())
        else if (_payments.isEmpty) const Text('No payments recorded yet.')
        else for (final payment in _payments)
          Card(child: ListTile(
            leading: const Icon(Icons.check_circle_outline),
            title: Text('LKR ${formatCents(payment['amount_cents'] as int)}'),
            subtitle: Text('${payment['payment_date']}'
              '${(payment['reference'] as String).isEmpty ? '' : ' • ${payment['reference']}'}'
              '${(payment['note'] as String).isEmpty ? '' : '\n${payment['note']}'}'),
            isThreeLine: (payment['note'] as String).isNotEmpty,
          )),
        const SizedBox(height: 8),
        const Text('Payments reduce this account balance only. They are not automatically added to your expense ledger, to avoid double-counting.'),
      ]),
    );
  }
}

class _AccountPaymentDialog extends StatefulWidget {
  const _AccountPaymentDialog({required this.accountId, required this.outstanding});
  final String accountId;
  final int outstanding;

  @override
  State<_AccountPaymentDialog> createState() => _AccountPaymentDialogState();
}

class _AccountPaymentDialogState extends State<_AccountPaymentDialog> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _note = TextEditingController();
  DateTime _date = DateTime.now();
  String? _error;

  @override
  void dispose() { _amount.dispose(); _reference.dispose(); _note.dispose(); super.dispose(); }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(context: context, initialDate: _date,
      firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (picked != null && mounted) setState(() => _date = picked);
  }

  void _save() {
    final amount = parseCents(_amount.text);
    if (amount == null || amount <= 0 || amount > widget.outstanding ||
        _reference.text.length > 120 || _note.text.length > 500) {
      setState(() => _error = 'Enter a valid payment not exceeding the outstanding balance.');
      return;
    }
    Navigator.pop(context, {
      'id': newId(), 'account_id': widget.accountId, 'amount_cents': amount,
      'payment_date': formatDate(_date), 'reference': _reference.text.trim(),
      'note': _note.text.trim(), 'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Record payment'),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text('Outstanding: LKR ${formatCents(widget.outstanding)}'),
      TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Payment amount (LKR)')),
      TextField(controller: _reference, decoration: const InputDecoration(labelText: 'Reference (optional)')),
      TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)')),
      ListTile(contentPadding: EdgeInsets.zero, title: Text('Payment date: ${formatDate(_date)}'),
        trailing: const Icon(Icons.calendar_month), onTap: _pickDate),
      if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _save, child: const Text('Save payment')),
    ],
  );
}
