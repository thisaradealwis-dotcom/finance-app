import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../due.dart';
import '../entry.dart';
import '../matching.dart';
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
  List<Link> _links = [];
  String _status = 'Choose a period, then tap Read SMS.';
  bool _busy = false;
  int _sinceMillis = 0;
  int? _untilExclusiveMillis;
  String _rangeLabel = 'All available';

  @override
  void initState() {
    super.initState();
    _setPreset('90');
  }

  Future<void> _chooseCustomRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1),
      initialDateRange: DateTimeRange(
        start: DateTime.fromMillisecondsSinceEpoch(_sinceMillis == 0
            ? now.subtract(const Duration(days: 30)).millisecondsSinceEpoch
            : _sinceMillis),
        end: now,
      ),
    );
    if (range == null || !mounted) return;
    setState(() {
      _sinceMillis = DateTime(range.start.year, range.start.month, range.start.day)
          .millisecondsSinceEpoch;
      _untilExclusiveMillis = DateTime(range.end.year, range.end.month, range.end.day + 1)
          .millisecondsSinceEpoch;
      _rangeLabel = '${formatDate(range.start)} to ${formatDate(range.end)}';
    });
  }

  void _setPreset(String value) {
    final now = DateTime.now();
    setState(() {
      switch (value) {
        case 'all':
          _sinceMillis = 0;
          _untilExclusiveMillis = DateTime(now.year, now.month, now.day + 1)
              .millisecondsSinceEpoch;
          _rangeLabel = 'All available';
          break;
        case '7':
        case '30':
        case '90':
          final days = int.parse(value);
          final start = now.subtract(Duration(days: days));
          _sinceMillis = DateTime(start.year, start.month, start.day).millisecondsSinceEpoch;
          _untilExclusiveMillis = DateTime(now.year, now.month, now.day + 1)
              .millisecondsSinceEpoch;
          _rangeLabel = 'Last $days days';
          break;
      }
    });
  }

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
      final raw = await _channel.invokeListMethod<Map>(
        'read',
        {
          'since': _sinceMillis,
          'until': _untilExclusiveMillis ?? DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch,
        },
      );
      final known = await widget.store.allIds();
      final existing = await widget.store.all();
      final links = await widget.store.links();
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
        await widget.store.addDueIfNew(due);
      }
      if (!mounted) return;
      setState(() {
        _payments = payments;
        _unread = unread;
        _existing = existing;
        _links = links;
        _status = '${payments.length} new payments to check. '
            'Bills found are under Bills & due dates.'
            '${(raw?.length ?? 0) >= 3000 ? ' Only the newest 3000 messages were read. Choose a shorter period for older ones.' : ''}';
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
      looksRepeated(p.amountCents, p.sms.date, p.shop, _existing) ||
      fromStatement(_links, p.amountCents, p.sms.date);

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
      appBar: AppBar(
        title: const Text('From SMS'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Choose SMS date range',
            onSelected: (value) {
              if (value == 'custom') {
                _chooseCustomRange();
              } else {
                _setPreset(value);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'all', child: Text('All available messages')),
              PopupMenuItem(value: '7', child: Text('Last 7 days')),
              PopupMenuItem(value: '30', child: Text('Last 30 days')),
              PopupMenuItem(value: '90', child: Text('Last 90 days')),
              PopupMenuItem(value: 'custom', child: Text('Custom date range…')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Import period: $_rangeLabel', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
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
