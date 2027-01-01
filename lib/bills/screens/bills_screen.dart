import 'package:flutter/material.dart';

import '../../core/app_files.dart';
import '../services/bills.dart';
import '../../core/design.dart';
import '../../records/models/entry.dart';
import '../../core/store.dart';
import '../../records/screens/entry_form.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final saved = await readAppJson(skippedBillsFile);
    _skipped = {...((saved['ids'] as List?) ?? const []).whereType<String>()};
    final records = await widget.store.all();
    if (!mounted) return;
    setState(() => _waiting = billsToMatch(records, _skipped, DateTime.now()));
  }

  Future<void> _skip(Entry e) async {
    _skipped.add(e.id);
    await writeAppJson(skippedBillsFile, {'ids': _skipped.toList()});
    await _load();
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
      body: waiting == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (waiting.isEmpty)
                  EmptyState(
                    icon: Icons.task_alt_rounded,
                    title: 'Nothing is waiting',
                    message: 'Every expense of the last 60 days has a bill or was marked.',
                    action: 'Go back',
                    onAction: () => Navigator.of(context).pop(),
                  )
                else
                  Text('${waiting.length} expenses of the last 60 days have no bill photo. '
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
