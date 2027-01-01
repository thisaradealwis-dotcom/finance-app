import 'package:flutter/material.dart';

import '../email_import/email.dart';
import '../email_import/email_file.dart';
import '../email_import/email_rules.dart';
import '../../records/models/entry.dart';
import '../../core/files.dart';
import '../../records/matching/matching.dart';
import '../sms/sms.dart';
import '../../core/store.dart';
import 'email_setup_screen.dart';
import 'senders_screen.dart';
import 'statement_screen.dart';

/// Reads receipt emails, pasted or from the file the optional Google script makes.
/// Nothing is saved without a tap.
class EmailScreen extends StatefulWidget {
  const EmailScreen({super.key, required this.store});
  final Store store;

  @override
  State<EmailScreen> createState() => _EmailScreenState();
}

class _EmailScreenState extends State<EmailScreen> {
  /// The last imported file, kept only while the app runs. Email text is not
  /// written to the phone.
  static EmailFile? _last;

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

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() => _run(() async {
        _choices = await SenderChoices.load();
        _file = _last;
        if (_file != null) {
          _sort();
          _status = _summary(_file!);
          await _check();
        }
      });

  String _summary(EmailFile file) => 'File made on ${file.created}. Receipts: ${_receipts.length}, '
      'offers: ${file.offers.length}.';

  /// Keeps the promotions, so the Offers screen and suggestions can use them.
  Future<void> _saveOffers(EmailFile file) async {
    for (final o in file.offers) {
      final date = DateTime.tryParse(o.date);
      if (date == null || _choices.status[o.from] == rejected) continue;
      await widget.store.saveSmsOffer(
          sender: o.from,
          fingerprint: o.subject,
          receivedAt: date.millisecondsSinceEpoch,
          maskedBody: mask(o.subject));
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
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
            MaterialPageRoute(builder: (_) => SendersScreen(choices: _choices, file: _file)));
        _sort();
        await _check();
      });

  Future<void> _addSafe() => _run(() async {
        final safe = [
          for (final r in _receipts)
            if (_warning(r) == null) r.receipt.toEntry()
        ];
        final added = await widget.store.saveNewEntries(safe);
        _status = 'Added $added records.';
        await _check();
      });

  /// An approved sender no rule reads: the user types the amount.
  Future<void> _typeAmount(EmailMessage m) async {
    var typed = '';
    var moneyIn = false;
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: moneyIn,
                  onChanged: (v) => redraw(() => moneyIn = v),
                  title: const Text('Money received'),
                ),
                Text(m.text.length > 1200 ? m.text.substring(0, 1200) : m.text,
                    style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    final cents = parseCents(typed);
    final date = DateTime.tryParse(m.date);
    if (ok != true) return;
    if (cents == null || cents <= 0 || date == null || m.id.isEmpty) {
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
        if (looksRepeated(r.receipt.amountCents, r.receipt.date, r.receipt.shop, records) ||
            fromStatement(links, r.receipt.amountCents, r.receipt.date))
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
        final text = await openTextFile();
        if (text == null) return;
        final file = parseEmailFile(text);
        _file = file;
        _receipts = [];
        _manual = [];
        _waiting = 0;
        _sort();
        _text.clear();
        _last = file;
        if (file != null) await _saveOffers(file);
        _status = file == null
            ? 'This is not the email file. Choose finance-email.json.'
            : _summary(file);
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

  String? _warning(FileReceipt item) {
    final r = item.receipt;
    if (_added.contains(r.id)) return 'This receipt was already added.';
    if (!item.verified) return 'Gmail could not confirm who sent this. Check it before adding.';
    if (item.fromBank) {
      return 'From a bank email. Do not add a card payment or money moved between your own accounts.';
    }
    if (r.kind == ReceiptKind.bankPayment) {
      return 'Paid to a bank. If it paid a credit card, do not add it: the card purchases are already spending.';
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
            Text('LKR ${formatCents(receipt.amountCents)}  •  ${formatDate(receipt.date)}'),
            Text('${receipt.moneyIn ? 'Money received  •  ' : ''}${receipt.category}'
                '${receipt.cash ? '  •  Paid by cash' : ''}'),
            if (warning != null) ...[
              const SizedBox(height: 8),
              Text(warning, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (!_added.contains(receipt.id)) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy ? null : () => _add(receipt),
                child: Text(warning != null
                    ? 'Add anyway'
                    : receipt.moneyIn
                        ? 'Add income'
                        : 'Add expense'),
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
      const Text('Import the file your Google script made (Drive, folder Finance Email), '
          'or paste one PickMe or iPay receipt. The app itself never connects to your mailbox.'),
      const SizedBox(height: 12),
      FilledButton(onPressed: _busy ? null : _import, child: const Text('Import email file')),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
              onPressed: () => _open(const EmailSetupScreen()), child: const Text('Set up the script')),
          TextButton(
              onPressed: () => _open(StatementScreen(store: widget.store)),
              child: const Text('Import a statement PDF')),
        ],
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
      if (file != null)
        const Text('Statement PDFs are in Drive: Finance Email, statements. Import them with the button above.'),
      TextButton(
          onPressed: _busy ? null : _senders,
          child: Text(_waiting > 0 ? 'New senders: $_waiting. Review' : 'Email senders')),
      if (file != null && _receipts.any((r) => _warning(r) == null))
        FilledButton.tonal(
            onPressed: _busy ? null : _addSafe, child: const Text('Add all safe receipts')),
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
        const Text('Not read yet. Press Email senders to set a reading rule, or check your email:'),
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
