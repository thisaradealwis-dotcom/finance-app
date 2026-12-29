import 'package:flutter/material.dart';

import '../email.dart';
import '../entry.dart';
import '../matching.dart';
import '../sms.dart';
import '../store.dart';

/// Reads a receipt email the user pastes. Nothing is saved without a tap.
class EmailScreen extends StatefulWidget {
  const EmailScreen({super.key, required this.store, this.initialText = ''});
  final Store store;
  final String initialText;

  @override
  State<EmailScreen> createState() => _EmailScreenState();
}

class _EmailScreenState extends State<EmailScreen> {
  final _text = TextEditingController();
  Receipt? _receipt;
  var _added = false;
  var _repeated = false;
  var _busy = false;
  var _status = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialText.isNotEmpty && widget.initialText.length <= 100000) {
      _text.text = widget.initialText;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _read();
      });
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    if (_busy) return;
    if (!isSafeReceiptEmailText(_text.text)) {
      setState(() {
        _receipt = null;
        _text.clear();
        _status = 'This message appears to contain a password, security code or sensitive account detail. It was not imported. Share only the receipt content.';
      });
      return;
    }
    final receipt = readReceipt(_text.text);
    if (receipt == null) {
      setState(() {
        _receipt = null;
        _status = 'Cannot read this. Only PickMe and iPay receipts are read so far. '
            'Copy the whole email and paste one at a time.';
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final ids = await widget.store.allIds();
      final records = await widget.store.all();
      final links = await widget.store.links();
      if (!mounted) return;
      setState(() {
        _receipt = receipt;
        _added = ids.contains(receipt.id);
        _repeated = looksRepeated(receipt.amountCents, receipt.date, receipt.shop, records) ||
            fromStatement(links, receipt.amountCents, receipt.date);
        _status = '';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _receipt = null;
          _status = 'Could not check existing records. Nothing was saved.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(Receipt receipt) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final added = await widget.store.saveNewEntries([receipt.toEntry()]);
      if (!mounted) return;
      setState(() {
        _receipt = null;
        _text.clear();
        _status = added == 1 ? 'Added to your records.' : 'This receipt was already added.';
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'Not saved. Check available storage and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _warning(Receipt r) {
    if (_added) return 'This receipt was already added.';
    if (r.kind == ReceiptKind.bankPayment) {
      return 'Paid to a bank. If it paid a credit card, do not add it: the card purchases are already spending.';
    }
    if (r.kind == ReceiptKind.transfer) {
      return 'A transfer. Add it only if it was real spending, not money sent to your own account.';
    }
    if (_repeated) return 'The same amount is already recorded near this date. It may be this payment.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final receipt = _receipt;
    final warning = receipt == null ? null : _warning(receipt);
    return Scaffold(
      appBar: AppBar(title: const Text('Email receipts')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('In Gmail or another email app, open a receipt and choose Share, then select Finance App. You can also paste the receipt below. Only PickMe and iPay formats are currently recognised. Nothing is saved until you approve it.'),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            minLines: 4,
            maxLines: 8,
            decoration: const InputDecoration(labelText: 'Paste a receipt', border: OutlineInputBorder()),
            onChanged: (_) {
              if (_receipt != null) setState(() => _receipt = null);
            },
          ),
          const SizedBox(height: 8),
          FilledButton(onPressed: _busy ? null : _read, child: const Text('Read receipt')),
          if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_status)),
          if (receipt != null)
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(receipt.shop, style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('LKR ${formatCents(receipt.amountCents)}  •  ${formatDate(receipt.date)}'),
                    Text('${receipt.category}${receipt.cash ? '  •  Paid by cash' : ''}'),
                    if (warning != null) ...[
                      const SizedBox(height: 8),
                      Text(warning, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ],
                    if (!_added) ...[
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: _busy ? null : () => _add(receipt),
                        child: Text(warning == null ? 'Add expense' : 'Add anyway'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
