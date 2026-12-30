import 'dart:convert';

import 'package:flutter/material.dart';
import '../bills.dart';
import '../entry.dart';
import '../store.dart';
import 'entry_form.dart';

/// Expenses still waiting for a bill photo or a reason.
class BillsToMatchScreen extends StatefulWidget {
  const BillsToMatchScreen({super.key, required this.store});
  final Store store;

  @override
  State<BillsToMatchScreen> createState() => _BillsToMatchScreenState();
}

class _BillsToMatchScreenState extends State<BillsToMatchScreen> {
  List<Entry>? _waiting;
  var _skipped = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await widget.store.readEncryptedPrivateSetting('bill-match-skipped');
      if (raw == null || raw.isEmpty) {
        _skipped = {};
      } else {
        final decoded = jsonDecode(raw);
        if (decoded is! Map || decoded['ids'] is! List) {
          throw const FormatException('Saved bill-match settings are invalid.');
        }
        _skipped = {(decoded['ids'] as List).whereType<String>().toList()};
      }
      final records = await widget.store.all();
      if (!mounted) return;
      setState(() {
        _waiting = billsToMatch(records, _skipped, DateTime.now());
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Bill-match settings could not be decrypted or loaded.');
    }
  }

  Future<void> _skip(Entry e) async {
    _skipped.add(e.id);
    try {
      await widget.store.writeEncryptedPrivateSetting(
        'bill-match-skipped',
        jsonEncode({'ids': _skipped.toList()}),
      );
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save this choice securely.');
    }
  }

  Future<void> _open(Entry e) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => EntryForm(store: widget.store, entry: e)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _waiting;
    return Scaffold(
      appBar: AppBar(title: const Text('Bills to match')),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : waiting == null
              ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(waiting.isEmpty
                    ? 'Nothing is waiting. Every expense of the last 60 days has a bill or was marked.'
                    : '${waiting.length} expenses of the last 60 days have no bill photo. '
                        'Tap one to add the photo or write why you spent it.'),
                for (final e in waiting)
                  Card(
                    child: ListTile(
                      title: Text('LKR ${formatCents(e.amountCents)}  •  ${e.date}'),
                      subtitle: Text(e.note.isEmpty ? e.category : '${e.note}\n${e.category}'),
                      trailing: TextButton(
                          onPressed: () => _skip(e), child: const Text('No bill')),
                      onTap: () => _open(e),
                    ),
                  ),
              ],
            ),
    );
  }
}
