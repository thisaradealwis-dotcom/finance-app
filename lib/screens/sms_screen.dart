import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../due.dart';
import '../entry.dart';
import '../sms.dart';
import '../store.dart';

/// Turns bank messages into records after the user confirms them.
class SmsScreen extends StatefulWidget {
  const SmsScreen({super.key, required this.store});

  final Store store;

  @override
  State<SmsScreen> createState() => _SmsScreenState();
}

class _SmsScreenState extends State<SmsScreen> {
  static const _channel = MethodChannel('finance/sms');

  List<Sms> _unread = [];
  List<Payment> _payments = [];
  List<Entry> _existing = [];
  String _status = 'Tap Read SMS to check the last 90 days.';
  bool _busy = false;

  Future<void> _read() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'Reading messages…';
      _payments = [];
      _unread = [];
      _existing = [];
    });
    try {
      final since = DateTime.now()
          .subtract(const Duration(days: 90))
          .millisecondsSinceEpoch;
      final raw = await _channel.invokeListMethod<Map>('read', {'since': since});
      final known = await widget.store.allIds();
      final existing = await widget.store.all();
      final payments = <Payment>[];
      final dues = <String, Due>{};
      final unread = <Sms>[];
      // Newest first, so the first bill seen for a title is the current one.
      for (final m in raw ?? <Map>[]) {
        final sender = m['sender'];
        final body = m['body'];
        final timestamp = m['date'];
        if (sender is! String || body is! String || timestamp is! num) continue;
        final sms = Sms(
          sender,
          body,
          DateTime.fromMillisecondsSinceEpoch(timestamp.toInt()),
        );
        if (sms.date.isAfter(DateTime.now().add(const Duration(days: 1))) ||
            !isMoneyMessage(sms.sender, sms.body)) {
          continue;
        }
        final payment = readPayment(sms);
        final due = readDue(sms);
        if (payment != null) {
          if (!known.contains(payment.id)) payments.add(payment);
        } else if (due != null) {
          dues.putIfAbsent(due.title, () => due);
        } else {
          unread.add(sms);
        }
      }
      for (final due in dues.values) {
        await widget.store.refreshDueFromSms(due);
      }
      if (!mounted) return;
      setState(() {
        _payments = payments;
        _unread = unread;
        _existing = existing;
        _status = '${payments.length} new payments to check. '
            'Bills found are under To pay.';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _status = e.code == 'denied'
          ? 'Permission not given. Open phone Settings, Apps, finance_app, '
              'Permissions, SMS, Allow.'
          : 'Could not read SMS: ${e.message}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Could not process SMS: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _looksRepeated(Payment p) =>
      looksRepeated(p.amountCents, p.sms.date, p.shop, _existing);

  Future<void> _add(List<Payment> chosen) async {
    if (_busy) return;
    final unique = <String, Payment>{for (final payment in chosen) payment.id: payment};
    final adding = unique.values.toList();
    if (adding.isEmpty) return;
    setState(() => _busy = true);
    try {
      // One database transaction: either the selected batch is saved, or none
      // of it is. Re-running the same import safely ignores existing IDs.
      final added = await widget.store.saveNewEntries(
        adding.map((payment) => payment.toEntry()).toList(),
      );
      final latest = await widget.store.all();
      if (!mounted) return;
      setState(() {
        _existing = latest;
        _payments.removeWhere((payment) => unique.containsKey(payment.id));
        _status = 'Added $added. ${_payments.length} left to check.';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'No records from this batch were saved. Try again: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyUnread() async {
    try {
      final text = samples(_unread)
          .map((m) => '${m.sender} | ${mask(m.body)}')
          .join('\n\n');
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied. Remove names and addresses before sharing.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not copy message samples: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fresh = _payments.where((p) => !_looksRepeated(p)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('From SMS')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(_status),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _read,
            child: Text(_busy ? 'Please wait…' : 'Read SMS'),
          ),
          if (_payments.isNotEmpty) _heading('Payments found'),
          if (fresh.isNotEmpty)
            OutlinedButton(
              onPressed: _busy ? null : () => _add(fresh),
              child: Text('Add all ${fresh.length}'),
            ),
          for (final p in _payments)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('LKR ${formatCents(p.amountCents)}  ·  ${p.shop}'),
              subtitle: Text([
                formatDate(p.sms.date),
                p.category,
                if (_looksRepeated(p)) 'CHECK: same amount already recorded',
              ].join('  ·  ')),
              trailing: IconButton(
                tooltip: 'Add',
                icon: const Icon(Icons.add_circle),
                onPressed: _busy ? null : () => _add([p]),
              ),
            ),
          if (_unread.isNotEmpty) ...[
            _heading('Not understood yet (${_unread.length})'),
            OutlinedButton(onPressed: _copyUnread, child: const Text('Copy samples')),
            for (final m in _unread.take(50))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${m.sender}  ·  ${formatDate(m.date)}'),
                subtitle: Text(mask(m.body), maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
          ],
        ],
      ),
    );
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );
}
