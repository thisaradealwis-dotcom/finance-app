import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../entry.dart';
import '../sms.dart';

/// Shows whether this phone lets the app read bank messages.
/// Nothing is saved and nothing leaves the phone.
class SmsTestScreen extends StatefulWidget {
  const SmsTestScreen({super.key});

  @override
  State<SmsTestScreen> createState() => _SmsTestScreenState();
}

class _SmsTestScreenState extends State<SmsTestScreen> {
  static const _channel = MethodChannel('finance/sms');

  List<Sms> _found = [];
  String _status = 'Tap Read SMS to look at the last 90 days.';
  bool _busy = false;

  Future<void> _read() async {
    setState(() => _busy = true);
    var status = '';
    var found = <Sms>[];
    try {
      final since = DateTime.now()
          .subtract(const Duration(days: 90))
          .millisecondsSinceEpoch;
      final raw = await _channel.invokeListMethod<Map>('read', {'since': since});
      found = [
        for (final m in raw ?? <Map>[])
          if (isMoneyMessage(m['sender'] as String, m['body'] as String))
            Sms(
              m['sender'] as String,
              mask(m['body'] as String),
              DateTime.fromMillisecondsSinceEpoch(m['date'] as int),
            ),
      ];
      status = '${raw?.length ?? 0} messages read, ${found.length} about money.';
    } on PlatformException catch (e) {
      status = e.code == 'denied'
          ? 'Permission not given. Open phone Settings, Apps, Finance App. '
              'Tap the three dots, Allow restricted settings. '
              'Then Permissions, SMS, Allow.'
          : 'Could not read SMS: ${e.message}';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
      _found = found;
    });
  }

  Future<void> _copy() async {
    final text = samples(_found)
        .map((m) => '${m.sender} | ${m.body}')
        .join('\n\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied. Remove any names before sharing.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('SMS test')),
      body: Column(
        children: [
          Padding(padding: const EdgeInsets.all(16), child: Text(_status)),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: _busy ? null : _read,
                child: const Text('Read SMS'),
              ),
              if (_found.isNotEmpty)
                OutlinedButton(
                  onPressed: _copy,
                  child: const Text('Copy samples'),
                ),
            ],
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _found.length,
              itemBuilder: (_, i) => ListTile(
                title: Text('${_found[i].sender}  ·  ${formatDate(_found[i].date)}'),
                subtitle: Text(_found[i].body),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
