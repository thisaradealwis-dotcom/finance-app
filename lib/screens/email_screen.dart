import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';

import '../email.dart';
import '../email_file.dart';
import '../email_rules.dart';
import '../entry.dart';
import '../files.dart';
import '../matching.dart';
import '../sms.dart';
import '../store.dart';
import 'senders_screen.dart';
import 'statement_screen.dart';

/// Reads receipt emails, pasted or from the file the Google script makes.
/// Nothing is saved without a tap.
class EmailScreen extends StatefulWidget {
  const EmailScreen({super.key, required this.store, this.initialText = ''});
  final Store store;
  final String initialText;

  @override
  State<EmailScreen> createState() => _EmailScreenState();
}

class _EmailScreenState extends State<EmailScreen> {
  final _text = TextEditingController();
  List<FileReceipt> _receipts = [];
  EmailFile? _file;
  var _choices = SenderChoices();
  var _manual = <EmailMessage>[];
  var _waiting = 0;
  var _added = <String>{};
  var _repeated = <String>{};
  var _busy = false;
  var _status = '';
  var _driveExportAcknowledged = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialText.isNotEmpty && widget.initialText.length <= 100000) {
      _text.text = widget.initialText;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _read();
      });
    }
    SenderChoices.load(widget.store).then((c) async {
      if (!mounted) return;
      setState(() {
        _choices = c;
        _sort();
      });
      if (_file != null) {
        await _check();
        if (mounted) setState(() {});
      }
    });
  }

  /// Applies the sender choices to the imported file.
  void _sort() {
    final file = _file;
    if (file == null) return;
    final sorted = sortEmail(file, _choices);
    _receipts = sorted.receipts;
    _manual = sorted.manual;
    _waiting = sorted.waiting.length;
  }

  Future<void> _senders() => _run(() async {
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => SendersScreen(choices: _choices, store: widget.store, file: _file)));
        _sort();
        await _check();
      });

  /// An approved sender no rule reads: the user types the amount.
  Future<void> _typeAmount(EmailMessage m) async {
    var typed = '';
    var moneyIn = false;
    var senderConfirmed = m.verified;
    var dateConfirmed = false;
    var dateSelectedByUser = false;
    var selectedDate = DateTime.tryParse(m.date) ?? DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, redraw) => AlertDialog(
          title: Text(m.from),
          content: SingleChildScrollView(
            child: Column(
              children: [
                TextField(
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount (LKR)'),
                  onChanged: (v) => redraw(() => typed = v),
                ),
                if (!m.verified) ...[
                  const Text('Gmail could not verify this sender. Check the original email before recording it.'),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: senderConfirmed,
                    onChanged: (value) => redraw(() => senderConfirmed = value == true),
                    title: const Text('I checked the original email and trust this sender.'),
                  ),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Actual transaction date'),
                  subtitle: Text(formatDate(selectedDate)),
                  trailing: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: selectedDate,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now().add(const Duration(days: 366)),
                    );
                    if (picked != null) redraw(() {
                      selectedDate = DateTime(picked.year, picked.month, picked.day);
                      dateSelectedByUser = true;
                      dateConfirmed = false;
                    });
                  },
                ),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Expense')),
                    ButtonSegment(value: true, label: Text('Income')),
                  ],
                  selected: {moneyIn},
                  onSelectionChanged: (values) => redraw(() => moneyIn = values.first),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: dateConfirmed,
                  onChanged: dateSelectedByUser
                      ? (value) => redraw(() => dateConfirmed = value == true)
                      : null,
                  title: const Text('Choose the actual date above, then confirm it is the bill or transaction date, not just the email date.'),
                ),
                Text(m.text.length > 1200 ? m.text.substring(0, 1200) : m.text,
                    style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: ((!m.verified && !senderConfirmed) ||
                      !dateConfirmed ||
                      (parseCents(typed) ?? 0) <= 0)
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final cents = parseCents(typed);
    final date = selectedDate;
    final paymentKind = classifyEmailReceiptKind(m.text, payee: m.from);
    if (ok != true) return;
    if (paymentKind != ReceiptKind.spend) {
      setState(() => _status = paymentKind == ReceiptKind.cardRepayment
          ? 'This is a credit-card repayment. It must settle the card balance, not be recorded as a second expense.'
          : paymentKind == ReceiptKind.loanRepayment
              ? 'This is a loan or lease repayment. Review the loan balance and split principal and interest before recording.'
              : paymentKind == ReceiptKind.transfer
                  ? 'This is a transfer. Confirm whether it moved money between your own accounts before recording it.'
                  : 'This is a bank payment. Confirm the account and payment purpose before recording it.');
      return;
    }
    if (cents == null || cents <= 0 || m.id.isEmpty) {
      setState(() => _status = 'Not saved. Enter a valid amount.');
      return;
    }
    await _run(() async {
      final added = await widget.store.saveNewEntries([
        Receipt(
          id: 'email-msg-${m.id}',
          amountCents: cents,
          date: date,
          shop: m.from,
          category: moneyIn ? 'Other income' : 'Other',
          moneyIn: moneyIn,
        ).toEntry()
      ]);
      _status = added == 1 ? 'Added to your records.' : 'This email was already added.';
      await _check();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// Finds which receipts are already recorded.
  Future<void> _check() async {
    final ids = await widget.store.allIds();
    final records = await widget.store.all();
    final links = await widget.store.links();
    _added = {
      for (final r in _receipts)
        if (ids.contains(r.receipt.id)) r.receipt.id,
      for (final m in _manual)
        if (ids.contains('email-msg-${m.id}')) 'email-msg-${m.id}'
    };
    _repeated = {
      for (final r in _receipts)
        if (r.receipt.amountCents > 0 &&
            (looksRepeated(r.receipt.amountCents, r.receipt.date, r.receipt.shop, records) ||
             fromStatement(links, r.receipt.amountCents, r.receipt.date)))
          r.receipt.id
    };
  }

  /// Runs one step at a time and shows what went wrong.
  Future<void> _run(Future<void> Function() step) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await step();
    } catch (error) {
      _status = 'Something went wrong: $error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read() => _run(() async {
        if (!isSafeReceiptEmailText(_text.text)) {
          _file = null;
          _receipts = [];
          _manual = [];
          _status = 'This content may contain credentials or sensitive account details. It was not imported.';
          _text.clear();
          return;
        }
        final receipt = readReceipt(_text.text);
        _file = null;
        _manual = [];
        _waiting = 0;
        _receipts = receipt == null ? [] : [FileReceipt(receipt, verified: true)];
        _status = receipt == null
            ? 'Cannot read this. Only PickMe and iPay receipts are read so far. '
                'Copy the whole email and paste one at a time.'
            : '';
        await _check();
      });

  Future<void> _import() => _run(() async {
        if (!_driveExportAcknowledged) {
          _status = 'Confirm the Google Drive privacy warning before importing.';
          return;
        }
        final text = await openTextFile();
        if (text == null) return;
        final file = parseEmailFile(text);
        _file = file;
        _receipts = [];
        _manual = [];
        _waiting = 0;
        _sort();
        _text.clear();
        _status = file == null
            ? 'This file is invalid or contains unsupported content. Choose a finance-email export.'
            : 'File made on ${file.created}. Receipts: ${_receipts.length}, '
                'offers: ${file.offers.length}.';
        await _check();
      });

  Future<void> _reviewAndAdd(FileReceipt item) async {
    final original = item.receipt;
    if (_added.contains(original.id) || original.kind != ReceiptKind.spend) return;
    final amount = TextEditingController(
      text: item.amountNeedsReview ? '' : formatCents(original.amountCents),
    );
    var date = item.dateNeedsReview ? DateTime.now() : original.date;
    var moneyIn = original.moneyIn;
    var category = moneyIn
        ? (incomeCategories.contains(original.category) ? original.category : 'Other income')
        : (expenseCategories.contains(original.category) ? original.category : 'Other');
    var senderConfirmed = item.verified;
    var dateConfirmed = false;
    var dateSelectedByUser = false;
    var duplicateConfirmed = !_repeated.contains(original.id);
    try {
      final reviewed = await showDialog<Receipt>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, refresh) => AlertDialog(
            title: const Text('Review imported bill or receipt'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(original.shop, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (item.amountNeedsReview)
                    const Text('The amount was not extracted. Enter it from the original email or bill.'),
                  if (item.dateNeedsReview)
                    const Text('The date was not extracted reliably. Choose the actual bill or transaction date.'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: amount,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Amount (LKR)'),
                    onChanged: (_) => refresh(() {}),
                  ),
                  const SizedBox(height: 12),
                  const Text('Actual bill or transaction date'),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: dialogContext,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now().add(const Duration(days: 366)),
                      );
                      if (picked != null) refresh(() {
                        date = DateTime(picked.year, picked.month, picked.day);
                        dateSelectedByUser = true;
                        dateConfirmed = false;
                      });
                    },
                    icon: const Icon(Icons.calendar_today),
                    label: Text(formatDate(date)),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Expense'), icon: Icon(Icons.north_east)),
                      ButtonSegment(value: true, label: Text('Income'), icon: Icon(Icons.south_west)),
                    ],
                    selected: {moneyIn},
                    onSelectionChanged: (values) => refresh(() {
                      moneyIn = values.first;
                      category = moneyIn ? 'Other income' : 'Other';
                    }),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      for (final value in moneyIn ? incomeCategories : expenseCategories)
                        DropdownMenuItem(value: value, child: Text(value)),
                    ],
                    onChanged: (value) {
                      if (value != null) refresh(() => category = value);
                    },
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: dateConfirmed,
                    onChanged: dateSelectedByUser
                        ? (value) => refresh(() => dateConfirmed = value == true)
                        : null,
                    title: const Text('Choose the actual date above, then confirm it is the bill or transaction date, not just the email date.'),
                  ),
                  if (!item.verified) ...[
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: senderConfirmed,
                      onChanged: (value) => refresh(() => senderConfirmed = value == true),
                      title: const Text('I checked the original email and trust this sender.'),
                    ),
                  ],
                  if (!duplicateConfirmed) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: duplicateConfirmed,
                      onChanged: (value) => refresh(() => duplicateConfirmed = value == true),
                      title: const Text('I checked the ledger and this is not a duplicate.'),
                    ),
                  ],
                  const Text(
                    'The email date may be the received date, not the actual bill date. Confirm it against the original email or bill.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: ((!item.verified && !senderConfirmed) ||
                        !dateConfirmed ||
                        (!duplicateConfirmed)) ||
                        (parseCents(amount.text) ?? 0) <= 0
                    ? null
                    : () {
                        final cents = parseCents(amount.text);
                        if (cents == null || cents <= 0) return;
                        Navigator.pop(dialogContext, Receipt(
                          id: original.id,
                          amountCents: cents,
                          date: date,
                          shop: original.shop,
                          category: category,
                          kind: original.kind,
                          cash: original.cash,
                          moneyIn: moneyIn,
                        ));
                      },
                child: const Text('Confirm and add'),
              ),
            ],
          ),
        ),
      );
      if (reviewed != null) await _add(reviewed);
    } finally {
      amount.dispose();
    }
  }

  Future<void> _add(Receipt receipt) => _run(() async {
        final added = await widget.store.saveNewEntries([receipt.toEntry()]);
        _status = added == 1 ? 'Added to your records.' : 'This receipt was already added.';
        if (_file == null) {
          _receipts = [];
          _text.clear();
        }
        await _check();
      });

  Future<void> _matchLiabilityReceipt(Receipt receipt) async {
    final digest = await Sha256().hash(utf8.encode(
      '${receipt.id}|${receipt.amountCents}|${formatDate(receipt.date)}|${receipt.kind.name}',
    ));
    final fingerprint = base64UrlEncode(digest.bytes).replaceAll('=', '');
    final sourceFingerprint = 'email-$fingerprint';
    if (await widget.store.hasLiabilityPayment(sourceFingerprint)) {
      if (mounted) setState(() => _added.add(receipt.id));
      return;
    }
    final freshAccounts = await widget.store.financialAccounts();
    if (!mounted) return;
    final matchingAccounts = freshAccounts.where((account) {
      final type = account['account_type'];
      return receipt.kind == ReceiptKind.cardRepayment
          ? type == 'creditCard'
          : type == 'loan' || type == 'lease';
    }).toList();

    if (matchingAccounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(receipt.kind == ReceiptKind.cardRepayment
            ? 'Add the credit card account before matching this email payment.'
            : 'Add the loan or lease account before matching this email payment.'),
      ));
      return;
    }

    String? selectedAccountId = matchingAccounts.first['id'] as String;
    final principalController = TextEditingController();
    final interestController = TextEditingController();
    String? validationMessage;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Match email payment to liability'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Detected payment: LKR ${formatCents(receipt.amountCents)}'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedAccountId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Card, loan or lease'),
                  items: [
                    for (final account in matchingAccounts)
                      DropdownMenuItem(
                        value: account['id'] as String,
                        child: Text(
                          '${account['name']} · LKR ${formatCents(account['outstanding_cents'] as int)} outstanding',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => updateDialog(() {
                    selectedAccountId = value;
                    validationMessage = null;
                  }),
                ),
                if (receipt.kind == ReceiptKind.loanRepayment) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Use the loan statement to split principal and interest. Do not guess.',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: principalController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Principal paid (LKR)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: interestController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Interest paid (LKR)', border: OutlineInputBorder()),
                  ),
                ] else
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(
                      'The full card payment reduces the card liability. It is not a second expense.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                if (validationMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(validationMessage!, style: TextStyle(color: Theme.of(dialogContext).colorScheme.error)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (selectedAccountId == null) {
                  updateDialog(() => validationMessage = 'Select an account.');
                  return;
                }
                if (receipt.kind == ReceiptKind.loanRepayment) {
                  final principal = parseCents(principalController.text);
                  final interest = parseCents(interestController.text);
                  if (principal == null || interest == null ||
                      principal < 0 || interest < 0 ||
                      principal + interest != receipt.amountCents) {
                    updateDialog(() => validationMessage =
                        'Principal and interest must add up to the email payment exactly.');
                    return;
                  }
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Confirm and update'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || confirmed != true || selectedAccountId == null) {
      principalController.dispose();
      interestController.dispose();
      return;
    }
    final principal = receipt.kind == ReceiptKind.cardRepayment
        ? receipt.amountCents
        : parseCents(principalController.text)!;
    final interest = receipt.kind == ReceiptKind.cardRepayment
        ? 0
        : parseCents(interestController.text)!;
    principalController.dispose();
    interestController.dispose();

    setState(() => _busy = true);
    try {
      await widget.store.recordLiabilityPayment(
        id: 'email-liability-$fingerprint',
        accountId: selectedAccountId!,
        sourceFingerprint: sourceFingerprint,
        paymentKind: receipt.kind == ReceiptKind.cardRepayment
            ? 'cardRepayment'
            : 'loanRepayment',
        amountCents: receipt.amountCents,
        principalCents: principal,
        interestCents: interest,
        occurredOn: formatDate(receipt.date),
      );
      if (!mounted) return;
      setState(() {
        _added.add(receipt.id);
        _busy = false;
        _status = receipt.kind == ReceiptKind.cardRepayment
            ? 'Card repayment matched. The card balance was reduced without adding a second expense.'
            : 'Loan repayment matched. Principal reduced the loan balance and interest was recorded as an expense.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Repayment was not saved: ${error.toString()}'),
      ));
    }
  }

  String? _warning(FileReceipt item) {
    final r = item.receipt;
    if (_added.contains(r.id)) return 'This receipt was already added.';
    if (!item.verified) return 'Gmail could not confirm who sent this. Check it before adding.';
    if (r.kind == ReceiptKind.cardRepayment) {
      return 'Credit-card repayment. Do not add it as a second expense; match it to the card liability.';
    }
    if (r.kind == ReceiptKind.loanRepayment) {
      return 'Loan or lease repayment. Review the liability and split principal from interest before recording.';
    }
    if (r.kind == ReceiptKind.bankPayment) {
      return 'Paid to a bank. Confirm the destination account and payment purpose before recording.';
    }
    if (r.kind == ReceiptKind.transfer) {
      return 'A transfer. Add it only if it was real spending, not money sent to your own account.';
    }
    if (_repeated.contains(r.id)) return 'The same amount is already recorded near this date. It may be this payment.';
    return null;
  }

  Widget _card(FileReceipt item) {
    final receipt = item.receipt;
    final warning = _warning(item);
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(receipt.shop, style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('${item.amountNeedsReview ? 'Amount needs review' : 'LKR ${formatCents(receipt.amountCents)}'}  •  ${item.dateNeedsReview ? 'Date needs review' : formatDate(receipt.date)}'),
            Text('${receipt.moneyIn ? 'Money received  •  ' : ''}${receipt.category}'
                '${receipt.cash ? '  •  Paid by cash' : ''}'),
            if (warning != null) ...[
              const SizedBox(height: 8),
              Text(warning, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (!_added.contains(receipt.id) &&
                item.verified &&
                (receipt.kind == ReceiptKind.cardRepayment || receipt.kind == ReceiptKind.loanRepayment)) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy ? null : () => _matchLiabilityReceipt(receipt),
                child: const Text('Match repayment to liability'),
              ),
            ],
            if (!_added.contains(receipt.id) && receipt.kind == ReceiptKind.spend) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy ? null : () => _reviewAndAdd(item),
                child: const Text('Review and add as income or expense'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final rows = <Widget>[
      const Text('Google Apps Script runs in your Google account with Gmail read-only access and searches configured senders plus finance-related subjects. It saves the email JSON in Finance Email and bank PDF attachments in Finance Email/statements. Import the JSON here; import statement PDFs separately from Bank statements. The Drive export is not end-to-end encrypted, so do not share it. Do not configure GEMINI_KEY: the script can send email content to an external AI service.'),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: _driveExportAcknowledged,
        onChanged: _busy ? null : (value) => setState(() => _driveExportAcknowledged = value == true),
        title: const Text('I understand the Google Drive export is not end-to-end encrypted.'),
      ),
      const SizedBox(height: 8),
      const Text('Import the file from Drive (folder Finance Email), or share/paste one PickMe or iPay receipt.'),
      const SizedBox(height: 12),
      FilledButton(onPressed: _busy || !_driveExportAcknowledged ? null : _import, child: const Text('Import email file')),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: _busy
            ? null
            : () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => StatementScreen(store: widget.store)),
                ),
        icon: const Icon(Icons.picture_as_pdf_outlined),
        label: const Text('Import statement PDFs from Drive'),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _text,
        minLines: 2,
        maxLines: 8,
        decoration: const InputDecoration(labelText: 'Paste a receipt', border: OutlineInputBorder()),
        onChanged: (_) {
          if (_receipts.isNotEmpty && _file == null) setState(() => _receipts = []);
        },
      ),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: _busy ? null : _read, child: const Text('Read receipt')),
      if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_status)),
      const SizedBox(height: 8),
      TextButton(
          onPressed: _busy ? null : _senders,
          child: Text(_waiting > 0 ? 'Senders awaiting approval: $_waiting. Review' : 'Email senders')),
      for (final r in _receipts) _card(r),
      for (final m in _manual)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(m.subject),
          subtitle: Text('${m.date}  ·  ${m.from}'),
          trailing: _added.contains('email-msg-${m.id}') ? const Icon(Icons.check) : null,
          onTap: _busy || _added.contains('email-msg-${m.id}') ? null : () => _typeAmount(m),
        ),
      if (file != null && file.unread.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text('Not read yet (check these in your email):'),
        for (final e in file.unread.entries) Text('${e.key}: ${e.value}'),
      ],
      if (file != null && file.offers.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('Offers', style: Theme.of(context).textTheme.titleMedium),
        for (final o in file.offers)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(o.subject),
            subtitle: Text('${o.date}  ·  ${o.from}'),
          ),
      ],
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Email receipts')),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i],
      ),
    );
  }
}
