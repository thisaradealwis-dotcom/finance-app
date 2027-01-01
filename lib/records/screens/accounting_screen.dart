import 'package:flutter/material.dart';

import '../../core/store.dart';
import '../accounting/accounting.dart';
import '../models/entry.dart';

/// User-facing local ledger for bank accounts, wallets, cards and personal
/// payments. Every save is posted atomically through Store.
class AccountingScreen extends StatefulWidget {
  const AccountingScreen({super.key, required this.store});
  final Store store;

  @override
  State<AccountingScreen> createState() => _AccountingScreenState();
}

class _AccountingScreenState extends State<AccountingScreen> {
  bool _busy = false;
  List<LedgerAccount> _accounts = [];
  List<Map<String, Object?>> _transactions = [];
  ({int spendingCents, int incomeCents}) _totals = (spendingCents: 0, incomeCents: 0);
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final values = await Future.wait([
        widget.store.accountingAccounts(),
        widget.store.accountingTransactions(),
        widget.store.accountingTotals(),
      ]);
      if (!mounted) return;
      setState(() {
        _accounts = values[0] as List<LedgerAccount>;
        _transactions = values[1] as List<Map<String, Object?>>;
        _totals = values[2] as ({int spendingCents, int incomeCents});
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not load accounting records: $error');
    }
  }

  Future<void> _addAccount() async {
    final name = TextEditingController();
    final opening = TextEditingController(text: '0');
    var kind = AccountKind.bank;
    var provider = '';
    var openingDate = DateTime.now();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, redraw) => AlertDialog(
        title: const Text('Add an account or wallet'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<AccountKind>(
            initialValue: kind,
            decoration: const InputDecoration(labelText: 'Account type'),
            items: const [
              DropdownMenuItem(value: AccountKind.bank, child: Text('Bank account')),
              DropdownMenuItem(value: AccountKind.wallet, child: Text('E-wallet')),
              DropdownMenuItem(value: AccountKind.cash, child: Text('Cash')),
              DropdownMenuItem(value: AccountKind.loanReceivable, child: Text('Money lent to others')),
              DropdownMenuItem(value: AccountKind.loanPayable, child: Text('Money borrowed')),
            ],
            onChanged: (value) { if (value != null) redraw(() => kind = value); },
          ),
          const SizedBox(height: 12),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Account name')),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(labelText: 'Bank / provider (optional)'),
            onChanged: (value) => provider = value,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: opening,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Opening balance (LKR)'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final selected = await showDatePicker(
                context: context,
                initialDate: openingDate,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (selected != null) redraw(() => openingDate = selected);
            },
            icon: const Icon(Icons.calendar_today),
            label: Text('Opening balance date: ${formatDate(openingDate)}'),
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save account')),
        ],
      )),
    );
    if (result != true) { name.dispose(); opening.dispose(); return; }
    final cents = parseCents(opening.text);
    try {
      if (cents == null || cents < 0 || name.text.trim().isEmpty) {
        throw ArgumentError('Enter a name and a valid opening balance.');
      }
      await widget.store.saveAccountingAccount(
        id: newId(), kind: kind, name: name.text.trim(),
        provider: provider, openingBalanceCents: cents,
        openingDate: formatDate(openingDate),
      );
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      name.dispose();
      opening.dispose();
    }
  }

  Future<void> _addTransaction() async {
    if (_accounts.isEmpty) {
      setState(() => _error = 'Add a bank account, wallet or cash account first.');
      return;
    }
    final amount = TextEditingController();
    final category = TextEditingController(text: 'Other');
    final counterparty = TextEditingController();
    final note = TextEditingController();
    String? relatedTransactionId;
    var kind = TransactionKind.expense;
    var date = formatDate(DateTime.now());
    var paymentChannel = 'other';
    String? source;
    String? destination;
    var localError = '';
    bool needsSource(TransactionKind value) => {
      TransactionKind.expense, TransactionKind.cardPurchase,
      TransactionKind.cardPayment, TransactionKind.internalTransfer,
      TransactionKind.bankFee, TransactionKind.loanGiven,
      TransactionKind.loanReceived, TransactionKind.loanRepaymentReceived,
      TransactionKind.loanRepaymentMade, TransactionKind.giftGiven,
      TransactionKind.unclassifiedPayment,
    }.contains(value);
    bool needsDestination(TransactionKind value) => {
      TransactionKind.income, TransactionKind.cardPayment,
      TransactionKind.internalTransfer, TransactionKind.cardInterestOrFee,
      TransactionKind.refundToBank, TransactionKind.cardRefund,
      TransactionKind.loanGiven, TransactionKind.loanReceived,
      TransactionKind.loanRepaymentReceived, TransactionKind.loanRepaymentMade,
      TransactionKind.giftReceived, TransactionKind.sharedExpenseContribution,
      TransactionKind.unclassifiedReceipt,
    }.contains(value);
    Set<AccountKind> sourceKinds(TransactionKind value) {
      if (value == TransactionKind.cardPurchase) return {AccountKind.creditCard};
      if (value == TransactionKind.cardPayment || value == TransactionKind.internalTransfer ||
          value == TransactionKind.expense || value == TransactionKind.bankFee ||
          value == TransactionKind.loanGiven || value == TransactionKind.loanRepaymentMade ||
          value == TransactionKind.giftGiven || value == TransactionKind.unclassifiedPayment) {
        return {AccountKind.bank, AccountKind.wallet, AccountKind.cash};
      }
      if (value == TransactionKind.loanReceived) return {AccountKind.loanPayable};
      if (value == TransactionKind.loanRepaymentReceived) return {AccountKind.loanReceivable};
      return {AccountKind.bank, AccountKind.wallet, AccountKind.cash};
    }
    Set<AccountKind> destinationKinds(TransactionKind value) {
      if (value == TransactionKind.cardPayment || value == TransactionKind.cardInterestOrFee ||
          value == TransactionKind.cardRefund) return {AccountKind.creditCard};
      if (value == TransactionKind.loanGiven) return {AccountKind.loanReceivable};
      if (value == TransactionKind.loanReceived || value == TransactionKind.loanRepaymentReceived ||
          value == TransactionKind.income || value == TransactionKind.giftReceived ||
          value == TransactionKind.sharedExpenseContribution ||
          value == TransactionKind.unclassifiedReceipt ||
          value == TransactionKind.refundToBank) {
        return {AccountKind.bank, AccountKind.wallet, AccountKind.cash};
      }
      if (value == TransactionKind.loanRepaymentMade) return {AccountKind.loanPayable};
      return {AccountKind.bank, AccountKind.wallet, AccountKind.cash};
    }
    final selected = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(builder: (context, redraw) {
        final sources = _accounts.where((a) => sourceKinds(kind).contains(a.kind)).toList();
        final destinations = _accounts.where((a) => destinationKinds(kind).contains(a.kind)).toList();
        if (source == null || !sources.any((a) => a.id == source)) source = sources.isEmpty ? null : sources.first.id;
        if (destination == null || !destinations.any((a) => a.id == destination)) destination = destinations.isEmpty ? null : destinations.first.id;
        return AlertDialog(
          title: const Text('Record a financial event'),
          content: SizedBox(width: double.maxFinite, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<TransactionKind>(
                initialValue: kind,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Transaction type'),
                items: [
                  for (final value in TransactionKind.values)
                    DropdownMenuItem(value: value, child: Text(_kindLabel(value))),
                ],
                onChanged: (value) => redraw(() { kind = value!; source = null; destination = null; localError = ''; }),
              ),
              const SizedBox(height: 10),
              TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Amount (LKR)')),
              const SizedBox(height: 10),
              if ({TransactionKind.expense, TransactionKind.cardPurchase,
                TransactionKind.cardPayment, TransactionKind.internalTransfer,
                TransactionKind.bankFee, TransactionKind.cardInterestOrFee,
                TransactionKind.loanGiven, TransactionKind.loanReceived,
                TransactionKind.loanRepaymentReceived, TransactionKind.loanRepaymentMade,
                TransactionKind.giftGiven, TransactionKind.giftReceived,
                TransactionKind.sharedExpenseContribution,
                TransactionKind.unclassifiedPayment, TransactionKind.unclassifiedReceipt}.contains(kind))
                DropdownButtonFormField<String>(
                  initialValue: paymentChannel,
                  decoration: const InputDecoration(labelText: 'Payment channel'),
                  items: const [
                    DropdownMenuItem(value: 'online', child: Text('Online')),
                    DropdownMenuItem(value: 'inStore', child: Text('In-store')),
                    DropdownMenuItem(value: 'atm', child: Text('ATM')),
                    DropdownMenuItem(value: 'qr', child: Text('QR payment')),
                    DropdownMenuItem(value: 'bankTransfer', child: Text('Bank transfer')),
                    DropdownMenuItem(value: 'other', child: Text('Other / not specified')),
                  ],
                  onChanged: (value) => redraw(() => paymentChannel = value ?? 'other'),
                ),
              if (needsSource(kind)) DropdownButtonFormField<String>(
                key: ValueKey('source-${kind.name}'),
                initialValue: source,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'From / source account'),
                items: [for (final a in sources) DropdownMenuItem(value: a.id, child: Text(a.name))],
                onChanged: (value) => redraw(() => source = value),
              ),
              if (needsDestination(kind)) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('destination-${kind.name}'),
                  initialValue: destination,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'To / destination account'),
                  items: [for (final a in destinations) DropdownMenuItem(value: a.id, child: Text(a.name))],
                  onChanged: (value) => redraw(() => destination = value),
                ),
              ],
              if ({TransactionKind.expense, TransactionKind.income, TransactionKind.bankFee,
                TransactionKind.cardInterestOrFee, TransactionKind.giftGiven,
                TransactionKind.giftReceived}.contains(kind)) ...[
                const SizedBox(height: 10),
                TextField(controller: category, decoration: const InputDecoration(labelText: 'Category')),
              ],
              if ({TransactionKind.loanGiven, TransactionKind.loanReceived,
                TransactionKind.loanRepaymentReceived, TransactionKind.loanRepaymentMade,
                TransactionKind.giftGiven, TransactionKind.giftReceived,
                TransactionKind.sharedExpenseContribution, TransactionKind.unclassifiedReceipt,
                TransactionKind.unclassifiedPayment}.contains(kind)) ...[
                const SizedBox(height: 10),
                TextField(controller: counterparty, decoration: const InputDecoration(labelText: 'Person / counterparty')),
              ],
              if ({TransactionKind.sharedExpenseContribution, TransactionKind.refundToBank,
                TransactionKind.cardRefund}.contains(kind)) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: relatedTransactionId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Original purchase / shared expense'),
                  items: [
                    for (final row in _transactions)
                      if ({TransactionKind.expense.name, TransactionKind.cardPurchase.name,
                        TransactionKind.cardInterestOrFee.name}.contains(row['kind']))
                        DropdownMenuItem(
                          value: row['id'] as String,
                          child: Text('${row['date']} · LKR ${formatCents(row['amount_cents'] as int)} · ${row['note'] ?? row['kind']}'),
                        ),
                  ],
                  onChanged: (value) => redraw(() => relatedTransactionId = value),
                ),
              ],
              const SizedBox(height: 10),
              TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (optional)')),
              if (localError.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
                child: Text(localError, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              if ((needsSource(kind) && sources.isEmpty) || (needsDestination(kind) && destinations.isEmpty))
                const Padding(padding: EdgeInsets.only(top: 8),
                  child: Text('Create the required account first, or add a credit card under Credit cards, loans & leases.')),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () {
              final cents = parseCents(amount.text);
              if (cents == null || cents <= 0 ||
                  (needsSource(kind) && source == null) ||
                  (needsDestination(kind) && destination == null) ||
                  ({TransactionKind.sharedExpenseContribution, TransactionKind.refundToBank,
                    TransactionKind.cardRefund}.contains(kind) && relatedTransactionId == null)) {
                redraw(() => localError = 'Complete the required amount, account and original transaction details.');
                return;
              }
              Navigator.pop(context, true);
            }, child: const Text('Save transaction')),
          ],
        );
      }),
    );
    if (selected == true) {
      try {
        final event = LedgerTransaction(
          id: newId(), kind: kind, amountCents: parseCents(amount.text)!,
          date: date, sourceAccountId: needsSource(kind) ? source : null,
          destinationAccountId: needsDestination(kind) ? destination : null,
          category: category.text.trim(), paymentChannel: paymentChannel,
          counterparty: counterparty.text.trim(),
          note: note.text.trim(),
          relatedTransactionId: relatedTransactionId,
        );
        await widget.store.postAccountingTransaction(event);
        await _load();
      } catch (error) {
        if (mounted) setState(() => _error = '$error');
      }
    }
    amount.dispose(); category.dispose(); counterparty.dispose(); note.dispose();
  }

  String _kindLabel(TransactionKind value) => switch (value) {
    TransactionKind.expense => 'Expense / purchase',
    TransactionKind.income => 'Income received',
    TransactionKind.cardPurchase => 'Credit-card purchase',
    TransactionKind.cardPayment => 'Card payment',
    TransactionKind.internalTransfer => 'Transfer between my accounts',
    TransactionKind.bankFee => 'Bank / wallet transfer fee',
    TransactionKind.cardInterestOrFee => 'Card interest / fee',
    TransactionKind.refundToBank => 'Refund to bank / wallet',
    TransactionKind.cardRefund => 'Refund to credit card',
    TransactionKind.loanGiven => 'Loan given to someone',
    TransactionKind.loanReceived => 'Loan received from someone',
    TransactionKind.loanRepaymentReceived => 'Loan repayment received',
    TransactionKind.loanRepaymentMade => 'Loan repayment made',
    TransactionKind.giftReceived => 'Gift received',
    TransactionKind.giftGiven => 'Gift given',
    TransactionKind.sharedExpenseContribution => 'Meal / trip contribution received',
    TransactionKind.unclassifiedReceipt => 'Unclassified money received',
    TransactionKind.unclassifiedPayment => 'Unclassified payment sent',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Accounts & accounting')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _busy ? null : _addTransaction,
      icon: const Icon(Icons.add),
      label: const Text('Record event'),
    ),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
        if (_error != null) Card(child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!))),
        Row(children: [
          Expanded(child: _totalCard('Spending', _totals.spendingCents)),
          const SizedBox(width: 8),
          Expanded(child: _totalCard('Income', _totals.incomeCents)),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          const Expanded(child: Text('Your accounts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          TextButton.icon(onPressed: _addAccount, icon: const Icon(Icons.add), label: const Text('Add account')),
        ]),
        if (_accounts.isEmpty) const Text('No accounts yet. Add a bank, wallet or cash account to start.'),
        for (final account in _accounts)
          Card(child: ListTile(
            leading: Icon(account.kind == AccountKind.creditCard ? Icons.credit_card :
              account.kind == AccountKind.wallet ? Icons.account_balance_wallet :
              account.kind == AccountKind.cash ? Icons.payments_outlined : Icons.account_balance),
            title: Text(account.name),
            subtitle: Text(account.kind == AccountKind.creditCard ? 'Credit-card debt' : account.kind.name),
            trailing: Text('LKR ${formatCents(account.balanceCents)}'),
          )),
        const SizedBox(height: 16),
        const Text('Recent accounting events', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        if (_transactions.isEmpty) const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('No accounting events recorded yet.'),
        ),
        for (final row in _transactions)
          Card(child: ListTile(
            title: Text(_kindLabel(TransactionKind.values.byName(row['kind'] as String))),
            subtitle: Text('${row['date']} · ${row['note'] ?? ''}'),
            trailing: Text('LKR ${formatCents(row['amount_cents'] as int)}'),
          )),
      ]),
    ),
  );

  Widget _totalCard(String label, int cents) => Card(
    child: Padding(padding: const EdgeInsets.all(14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 6),
        Text('LKR ${formatCents(cents)}', style: const TextStyle(fontWeight: FontWeight.w800)),
      ],
    )),
  );
}
