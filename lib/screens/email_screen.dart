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
    final paymentKind = classifyEmailReceiptKind(m.text, payee: m.from);
    var classificationConfirmed = paymentKind == ReceiptKind.spend ||
        paymentKind == ReceiptKind.cardRepayment ||
        paymentKind == ReceiptKind.loanRepayment;
    var typed = '';
    var moneyIn = false;
    var senderConfirmed = m.verified;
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
                  onChanged: (v) => typed = v,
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: moneyIn,
                  onChanged: (v) => redraw(() => moneyIn = v),
                  title: const Text('Money received'),
                ),
                if (paymentKind == ReceiptKind.transfer || paymentKind == ReceiptKind.bankPayment) ...[
                  const SizedBox(height: 8),
                  const Text('This may be a transfer or bank payment. Check that it is not an own-account transfer or a card/loan repayment before counting it as income or expense.'),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: classificationConfirmed,
                    onChanged: (value) => redraw(() => classificationConfirmed = value == true),
                    title: const Text('I checked the payment and confirm its income/expense direction.'),
                  ),
                ],
                Text(m.text.length > 1200 ? m.text.substring(0, 1200) : m.text,
                    style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: ((!m.verified && !senderConfirmed) || !classificationConfirmed) ? null : () => Navigator.pop(context, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final cents = parseCents(typed);
    final suggestedDate = DateTime.tryParse(m.date) ?? DateTime.now();
    if (ok != true) return;
    if (paymentKind == ReceiptKind.cardRepayment || paymentKind == ReceiptKind.loanRepayment) {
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
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: suggestedDate.isAfter(DateTime.now()) ? DateTime.now() : suggestedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      helpText: 'Select the actual transaction date',
    );
    if (selectedDate == null) return;
    await _run(() async {
      final added = await widget.store.saveNewEntries([
        Receipt(
          id: 'email-msg-${m.id}',
          amountCents: cents,
          date: selectedDate,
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

  Future<String> _liabilitySourceFingerprint(Receipt receipt) async {
    final digest = await Sha256().hash(utf8.encode(
      '${receipt.id}|${receipt.amountCents}|${receipt.kind.name}',
    ));
    return 'email-${base64UrlEncode(digest.bytes).replaceAll('=', '')}';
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
        if (looksRepeated(r.receipt.amountCents, r.receipt.date, r.receipt.shop, records) ||
            fromStatement(links, r.receipt.amountCents, r.receipt.date))
          r.receipt.id
    };
    for (final item in _receipts) {
      final receipt = item.receipt;
      if (receipt.kind != ReceiptKind.cardRepayment &&
          receipt.kind != ReceiptKind.loanRepayment) continue;
      if (await widget.store.hasLiabilityPayment(
        await _liabilitySourceFingerprint(receipt),
      )) {
        _added.add(receipt.id);
      }
    }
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

  Future<void> _add(Receipt receipt) => _run(() async {
        final added = await widget.store.saveNewEntries([receipt.toEntry()]);
        _status = added == 1 ? 'Added to your records.' : 'This receipt was already added.';
        if (_file == null) {
          _receipts = [];
          _text.clear();
        }
        await _check();
      });

  Future<void> _confirmAndMatchLiabilityReceipt(FileReceipt item) async {
    final receipt = item.receipt;
    if (!item.verified) {
      var trusted = false;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) => AlertDialog(
            title: const Text('Verify repayment email'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Gmail could not confirm this sender. Check the original email before matching it to a card, loan or lease.'),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: trusted,
                onChanged: (value) => redraw(() => trusted = value == true),
                title: const Text('I checked the original email and trust this sender.'),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: trusted ? () => Navigator.pop(dialogContext, true) : null,
                child: const Text('Continue'),
              ),
            ],
          ),
        ),
      );
      if (accepted != true) return;
    }
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: receipt.date.isAfter(DateTime.now()) ? DateTime.now() : receipt.date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      helpText: 'Confirm the actual repayment date',
    );
    if (selectedDate == null) return;
    await _matchLiabilityReceipt(Receipt(
      id: receipt.id,
      amountCents: receipt.amountCents,
      date: selectedDate,
      shop: receipt.shop,
      category: receipt.category,
      kind: receipt.kind,
      cash: receipt.cash,
      moneyIn: receipt.moneyIn,
    ));
  }

  Future<void> _matchLiabilityReceipt(Receipt receipt) async {
    final sourceFingerprint = await _liabilitySourceFingerprint(receipt);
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

  Future<void> _confirmAndAddWithDirection(FileReceipt item, {required bool moneyIn}) async {
    final receipt = item.receipt;
    var senderConfirmed = item.verified;
    var classificationConfirmed =
        receipt.kind != ReceiptKind.bankPayment && receipt.kind != ReceiptKind.transfer;
    if (!item.verified ||
        receipt.kind == ReceiptKind.bankPayment ||
        receipt.kind == ReceiptKind.transfer) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, redraw) => AlertDialog(
            title: const Text('Confirm email before saving'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              if (!item.verified) ...[
                const Text('Gmail could not confirm the sender. Check the original email before recording it.'),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: senderConfirmed,
                  onChanged: (value) => redraw(() => senderConfirmed = value == true),
                  title: const Text('I checked the original email and trust this sender.'),
                ),
              ],
              if (receipt.kind == ReceiptKind.bankPayment ||
                  receipt.kind == ReceiptKind.transfer) ...[
                const SizedBox(height: 8),
                const Text('This may be a transfer or a payment to a bank. Do not count an own-account transfer, card repayment or loan principal as new income or spending.'),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: classificationConfirmed,
                  onChanged: (value) => redraw(() => classificationConfirmed = value == true),
                  title: const Text('I checked the payment and confirm its income/expense direction.'),
                ),
              ],
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: senderConfirmed && classificationConfirmed
                    ? () => Navigator.pop(dialogContext, true)
                    : null,
                child: const Text('Continue'),
              ),
            ],
          ),
        ),
      );
      if (accepted != true) return;
    }
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: receipt.date.isAfter(DateTime.now()) ? DateTime.now() : receipt.date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      helpText: 'Confirm the actual transaction date',
    );
    if (selectedDate == null) return;
    final reviewedReceipt = Receipt(
      id: receipt.id,
      amountCents: receipt.amountCents,
      date: selectedDate,
      shop: receipt.shop,
      category: receipt.category,
      kind: receipt.kind,
      cash: receipt.cash,
      moneyIn: receipt.moneyIn,
    );
    await _addWithDirection(reviewedReceipt, moneyIn: moneyIn);
  }

  Future<void> _addWithDirection(Receipt receipt, {required bool moneyIn}) => _add(
        Receipt(
          id: receipt.id,
          amountCents: receipt.amountCents,
          date: receipt.date,
          shop: receipt.shop,
          category: moneyIn ? 'Other income' : receipt.category,
          kind: receipt.kind,
          cash: receipt.cash,
          moneyIn: moneyIn,
        ),
      );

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
            Text('LKR ${formatCents(receipt.amountCents)}  •  ${formatDate(receipt.date)}'),
            Text('${receipt.moneyIn ? 'Money received  •  ' : ''}${receipt.category}'
                '${receipt.cash ? '  •  Paid by cash' : ''}'),
            if (warning != null) ...[
              const SizedBox(height: 8),
              Text(warning, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (!_added.contains(receipt.id) &&
                (receipt.kind == ReceiptKind.cardRepayment || receipt.kind == ReceiptKind.loanRepayment)) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy ? null : () => _confirmAndMatchLiabilityReceipt(item),
                child: const Text('Match repayment to liability'),
              ),
            ],
            if (!_added.contains(receipt.id) &&
                !_repeated.contains(receipt.id) &&
                (receipt.kind == ReceiptKind.spend ||
                    receipt.kind == ReceiptKind.bankPayment ||
                    receipt.kind == ReceiptKind.transfer)) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _confirmAndAddWithDirection(item, moneyIn: true),
                  icon: const Icon(Icons.south_west_rounded),
                  label: const Text('Add as income'),
                )),
                const SizedBox(width: 8),
                Expanded(child: FilledButton.icon(
                  onPressed: _busy ? null : () => _confirmAndAddWithDirection(item, moneyIn: false),
                  icon: const Icon(Icons.north_east_rounded),
                  label: const Text('Add as expense'),
                )),
              ]),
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
      const Text('Google Apps Script runs in your Google account with Gmail read-only access and searches configured senders plus finance-related subjects. It saves the email JSON in Finance Email and bank PDF attachments in Finance Email/statements. Import the JSON here; import statement PDFs separately from Bank statements. The Drive export is not end-to-end encrypted, so do not share it. Cloud AI is disabled by default. Enabling it requires both ENABLE_CLOUD_AI=true and a Gemini key; masked email text is sent to Google, and masking cannot guarantee removal of personal details. Keep it disabled for private financial mail. The app reviews imported records locally.'),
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
      appBar: AppBar(title: const Text('Email bills & receipts')),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i],
      ),
    );
  }
}
