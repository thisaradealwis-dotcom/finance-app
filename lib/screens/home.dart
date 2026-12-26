import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backup.dart';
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
  bool _loading = true;
  String? _error;

  String get _monthKey => formatDate(_month).substring(0, 7);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final key = _monthKey;
    if (mounted) setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await widget.store.month(key);
      if (mounted && key == _monthKey) {
        setState(() {
          _entries = entries;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted && key == _monthKey) {
        setState(() {
          _error = 'Could not load records: $error';
          _loading = false;
        });
      }
    }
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
    if (mounted) await _load();
  }

  Future<void> _openSms() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SmsScreen(store: widget.store)),
    );
    if (mounted) await _load();
  }

  Future<void> _export() async {
    final entries = await widget.store.all();
    await Clipboard.setData(ClipboardData(text: toCsv(entries)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Copied ${entries.length} records. Paste them somewhere safe.'),
    ));
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copyBackup() async {
    try {
      final backup = await widget.store.backup();
      await Clipboard.setData(ClipboardData(text: backup.encode()));
      if (mounted) {
        _say('Backup copied. Paste it into a private note or a message to yourself.');
      }
    } catch (error) {
      if (mounted) _say('Could not make a backup: $error');
    }
  }

  Future<void> _restore() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final backup = Backup.decode(data?.text ?? '');
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Restore this backup?'),
          content: Text('${backup.entries.length} records and ${backup.dues.length} bills. '
              'Newer changes on this phone are kept. Bill photos are not included.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
          ],
        ),
      );
      if (yes != true) return;
      final changed = await widget.store.restore(backup);
      if (!mounted) return;
      _say('Restored $changed rows.');
      await _load();
    } on FormatException {
      if (mounted) _say('Copy the whole backup text first, then try again.');
    } catch (error) {
      if (mounted) _say('Could not restore: $error');
    }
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
          PopupMenuButton<String>(
            tooltip: 'Backup and export',
            icon: const Icon(Icons.save_alt),
            onSelected: (choice) {
              if (choice == 'csv') _export();
              if (choice == 'backup') _copyBackup();
              if (choice == 'restore') _restore();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'backup', child: Text('Copy backup')),
              PopupMenuItem(value: 'restore', child: Text('Restore from copied backup')),
              PopupMenuItem(value: 'csv', child: Text('Copy as spreadsheet (CSV)')),
            ],
          ),
          IconButton(
            tooltip: 'From SMS',
            icon: const Icon(Icons.sms),
            onPressed: _openSms,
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
                tooltip: 'Previous month',
                onPressed: () => _moveMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(_monthKey, style: Theme.of(context).textTheme.titleMedium),
              IconButton(
                tooltip: 'Next month',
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
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              OutlinedButton(onPressed: _load, child: const Text('Retry')),
                            ],
                          ),
                        ),
                      )
                    : _entries.isEmpty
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
