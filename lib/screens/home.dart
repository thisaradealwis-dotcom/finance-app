import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../entry.dart';
import '../export.dart';
import '../store.dart';
import 'dues_screen.dart';
import 'entry_form.dart';
import 'sms_screen.dart';

/// One month of records with its totals.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});

  final Store store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Entry> _entries = [];

  String get _monthKey => formatDate(_month).substring(0, 7);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final key = _monthKey;
    final entries = await widget.store.month(key);
    if (mounted && key == _monthKey) setState(() => _entries = entries);
  }

  void _moveMonth(int step) {
    setState(() {
      _month = DateTime(_month.year, _month.month + step);
      _entries = [];
    });
    _load();
  }

  Future<void> _openForm([Entry? entry]) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EntryForm(store: widget.store, entry: entry),
      ),
    );
    await _load();
  }

  Future<void> _export() async {
    final entries = await widget.store.all();
    await Clipboard.setData(ClipboardData(text: toCsv(entries)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Copied ${entries.length} records. Paste them somewhere safe.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    var income = 0;
    var expense = 0;
    for (final e in _entries) {
      if (e.isIncome) {
        income += e.amountCents;
      } else {
        expense += e.amountCents;
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Finance App'),
        actions: [
          IconButton(
            tooltip: 'To pay',
            icon: const Icon(Icons.event),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => DuesScreen(store: widget.store)),
            ),
          ),
          IconButton(
            tooltip: 'Copy all records',
            icon: const Icon(Icons.copy),
            onPressed: _export,
          ),
          IconButton(
            tooltip: 'From SMS',
            icon: const Icon(Icons.sms),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => SmsScreen(store: widget.store)),
              );
              await _load();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openForm,
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _moveMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(_monthKey, style: Theme.of(context).textTheme.titleMedium),
              IconButton(
                onPressed: () => _moveMonth(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _total('Income', income),
                  _total('Expenses', expense),
                  const Divider(),
                  _total('Income minus expenses', income - expense),
                ],
              ),
            ),
          ),
          Expanded(
            child: _entries.isEmpty
                ? const Center(child: Text('No records this month. Tap Add.'))
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: _entries.length,
                    itemBuilder: (_, i) => _row(_entries[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _total(String label, int cents) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [Text(label), Text('LKR ${formatCents(cents)}')],
        ),
      );

  Widget _row(Entry e) => ListTile(
        leading: Icon(e.isIncome ? Icons.south_west : Icons.north_east),
        title: Text(e.category),
        subtitle: Text([e.date, if (e.note.isNotEmpty) e.note].join('  ·  ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (e.billFile.isNotEmpty) const Icon(Icons.receipt_long, size: 18),
            const SizedBox(width: 8),
            Text('${e.isIncome ? '+' : '-'} ${formatCents(e.amountCents)}'),
          ],
        ),
        onTap: () => _openForm(e),
      );
}
