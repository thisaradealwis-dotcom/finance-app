import 'package:flutter/material.dart';

import '../email_import/email_file.dart';
import '../email_import/email_rules.dart';
import '../../records/models/entry.dart';

/// New, approved and rejected senders, and the rule for reading each one.
class SendersScreen extends StatefulWidget {
  const SendersScreen({super.key, required this.choices, this.file});
  final SenderChoices choices;
  final EmailFile? file;

  @override
  State<SendersScreen> createState() => _SendersScreenState();
}

class _SendersScreenState extends State<SendersScreen> {
  SenderChoices get _choices => widget.choices;

  List<EmailMessage> _from(String sender) =>
      [for (final m in widget.file?.messages ?? <EmailMessage>[]) if (m.from == sender) m];

  Future<void> _keep() async {
    try {
      await _choices.save();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Not saved: $error')));
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _tell(String title, String text) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );

  Future<void> _approve(String sender) async {
    final wasRejected = _choices.status[sender] == rejected;
    _choices.status[sender] = approved;
    await _keep();
    if (!mounted) return;
    if (wasRejected) {
      await _tell('Remove the NRF label',
          'If you labelled an email from $sender NRF in Gmail, remove that label, or the script will not send their emails.');
    }
    if (mounted && _from(sender).isNotEmpty) await _rule(sender);
  }

  Future<void> _reject(String sender) async {
    _choices.status[sender] = rejected;
    await _keep();
    if (!mounted) return;
    await _tell('Rejected',
        'The app now ignores $sender. To stop the script copying their mail, label one of their emails NRF in Gmail when you have time.');
  }

  Future<void> _rule(String sender) async {
    final suggested = widget.file?.suggested[sender];
    final start = _choices.rules[sender] ??
        (suggested == null ? const SenderRule(amountLabel: '') : SenderRule.fromJson(suggested));
    final rule = await showDialog<SenderRule>(
      context: context,
      builder: (_) => _RuleDialog(sender: sender, start: start, samples: _from(sender)),
    );
    if (rule == null) return;
    _choices.rules[sender] = rule;
    _choices.status[sender] = approved;
    await _keep();
  }

  Future<void> _addRejected() async {
    var typed = '';
    final sender = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reject an address'),
        content: TextField(autofocus: true, onChanged: (v) => typed = v),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, typed), child: const Text('Reject')),
        ],
      ),
    );
    final clean = sender?.trim().toLowerCase() ?? '';
    if (clean.contains('@')) await _reject(clean);
  }

  Widget _tile(String sender) {
    final status = _choices.status[sender];
    final mail = _from(sender);
    final checked = mail.isEmpty || mail.every((m) => m.verified);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(sender, style: const TextStyle(fontWeight: FontWeight.w800)),
            if (mail.isNotEmpty) Text('${mail.length} emails  ·  ${mail.first.subject}'),
            if (!checked)
              Text('Gmail could not confirm this sender.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            Wrap(
              spacing: 8,
              children: [
                if (status != approved)
                  TextButton(onPressed: () => _approve(sender), child: const Text('Approve')),
                if (status != rejected)
                  TextButton(onPressed: () => _reject(sender), child: const Text('Reject')),
                if (status != rejected && mail.isNotEmpty)
                  TextButton(
                      onPressed: () => _rule(sender),
                      child: Text(_choices.rules.containsKey(sender) ? 'Change rule' : 'Set rule')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final sorted = file == null ? null : sortEmail(file, _choices);
    final waiting = sorted == null ? <String>[] : sorted.waiting.keys.toList();
    // A sender with a rule that missed some emails is already under Approved.
    final noRule = [
      for (final s in sorted?.noRule.keys ?? const <String>[])
        if (!_choices.status.containsKey(s)) s
    ]..sort();
    List<String> having(String status) =>
        [for (final e in _choices.status.entries) if (e.value == status) e.key]..sort();
    final rows = <Widget>[
      Text(file == null ? 'Import the email file to see new senders.' : 'New senders: ${waiting.length}'),
      for (final s in waiting) _tile(s),
      if (noRule.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text('Banks and shops not read yet. Set a rule to read their emails.'),
        for (final s in noRule) _tile(s),
      ],
      const SizedBox(height: 16),
      const Text('Approved'),
      for (final s in having(approved)) _tile(s),
      const SizedBox(height: 16),
      const Text('Rejected. Label them NRF in Gmail to stop the copying.'),
      for (final s in having(rejected)) _tile(s),
      OutlinedButton(onPressed: _addRejected, child: const Text('Reject an address')),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Email senders')),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i],
      ),
    );
  }
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({required this.sender, required this.start, required this.samples});
  final String sender;
  final SenderRule start;
  final List<EmailMessage> samples;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late final _amount = TextEditingController(text: widget.start.amountLabel);
  late final _date = TextEditingController(text: widget.start.dateLabel);
  late final _shop = TextEditingController(text: widget.start.shop);
  late var _moneyIn = widget.start.moneyIn;

  @override
  void dispose() {
    _amount.dispose();
    _date.dispose();
    _shop.dispose();
    super.dispose();
  }

  SenderRule get _rule => SenderRule(
      amountLabel: _amount.text.trim(),
      dateLabel: _date.text.trim(),
      moneyIn: _moneyIn,
      shop: _shop.text.trim());

  Widget _field(TextEditingController c, String label) => TextField(
      controller: c, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: label));

  @override
  Widget build(BuildContext context) {
    final sample = widget.samples.first;
    final reads = [for (final m in widget.samples) applyRule(_rule, m)].whereType<Object>().length;
    final found = applyRule(_rule, sample);
    return AlertDialog(
      title: Text('How to read ${widget.sender}'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _field(_amount, 'Words just before the amount'),
            _field(_date, 'Words just before the date (empty: email date)'),
            _field(_shop, 'Shop name'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _moneyIn,
              onChanged: (v) => setState(() => _moneyIn = v),
              title: const Text('Money received'),
            ),
            Text(found == null
                ? 'Latest email: nothing found yet.'
                : 'Latest email: LKR ${formatCents(found.amountCents)} on ${formatDate(found.date)}'),
            Text('Reads $reads of ${widget.samples.length} emails.'),
            const Divider(),
            Text(sample.text.length > 1200 ? sample.text.substring(0, 1200) : sample.text,
                style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
            onPressed: found == null ? null : () => Navigator.pop(context, _rule),
            child: const Text('Accept rule')),
      ],
    );
  }
}
