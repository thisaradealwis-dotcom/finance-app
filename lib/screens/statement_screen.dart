import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../entry.dart';
import '../dividend_advice.dart';
import '../matching.dart';
import '../sms.dart';
import '../statements.dart';
import '../store.dart';

/// Reads bank statement files, and shows what was done with every line.
class StatementScreen extends StatefulWidget {
  const StatementScreen({super.key, required this.store});

  final Store store;

  @override
  State<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends State<StatementScreen> {
  static const _channel = MethodChannel('finance/pdf');

  static const _labels = {
    'added': 'New record added',
    'matched': 'Matched with your record',
    'transfer': 'Own money moved, not counted',
    'cancelled': 'Charged and refunded, not counted',
    'ignored': 'Left out',
  };

  List<Link> _links = [];
  List<Entry> _records = [];
  String _status = 'Choose a PDF statement from your bank.';
  String _unreadText = '';
  int _savedPasswords = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final links = await widget.store.links();
    final records = await widget.store.all();
    var saved = 0;
    try {
      saved = await _channel.invokeMethod<int>('savedPasswords') ?? 0;
    } on MissingPluginException {
      // No phone underneath, as in a widget test.
    }
    if (mounted) {
      setState(() {
        _savedPasswords = saved;
        _links = links;
        _records = records;
      });
    }
  }

  /// Runs one change, then shows the result. Taps meanwhile do nothing.
  Future<void> _run(Future<void> Function() change) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await change();
      await _load();
    } on PlatformException catch (e) {
      if (mounted) setState(() => _status = 'Could not read the file: ${e.message}');
    } catch (e) {
      if (mounted) setState(() => _status = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The password, and whether to keep it on this phone. Null if cancelled.
  Future<(String, bool)?> _askPassword(bool wrong) {
    var typed = '';
    var remember = false;
    return showDialog<(String, bool)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, redraw) => AlertDialog(
          title: Text(wrong ? 'Wrong password. Try again' : 'Statement password'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  autofocus: true,
                  obscureText: true,
                  onChanged: (value) => typed = value,
                  onSubmitted: (value) => Navigator.pop(context, (value, remember)),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: remember,
                  onChanged: (value) => redraw(() => remember = value ?? false),
                  title: const Text('Remember on this phone'),
                  subtitle: const Text('Encrypted. Not put in backups.'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, (typed, remember)),
                child: const Text('Open')),
          ],
        ),
      ),
    );
  }

  /// The text of the chosen file, or null if the user gave up.
  Future<String?> _readText() async {
    var password = '';
    var remember = false;
    var tries = 0;
    while (true) {
      try {
        return await _channel
            .invokeMethod<String>('text', {'password': password, 'remember': remember});
      } on PlatformException catch (e) {
        if (e.code != 'password' || !mounted) rethrow;
        final typed = await _askPassword(tries++ > 0);
        if (typed == null) return null;
        (password, remember) = typed;
      }
    }
  }

  Future<void> _import() => _run(() async {
        if (await _channel.invokeMethod<bool>('pick') != true) return;
        try {
          if (mounted) setState(() => _status = 'Reading…');
          final text = await _readText();
          if (!mounted) return;
          if (text == null) {
            setState(() => _status = 'Cancelled.');
            return;
          }
          final dividend = parseDividendAdvice(text);
          if (dividend != null) {
            final id = 'dividend-' + [
              dividend.issuer.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
              formatDate(dividend.paymentDate),
              dividend.netCents.toString(),
              (dividend.shareCount ?? 0).toString(),
              (dividend.perShareCents ?? 0).toString(),
              (dividend.bankReference ?? 'no-ref').replaceAll(RegExp(r'[^A-Za-z0-9]'), ''),
            ].join('-');
            final existing = (await widget.store.all()).any((e) => e.id == id && !e.deleted);
            if (existing) {
              if (mounted) setState(() => _status = 'This dividend payment has already been imported.');
              return;
            }
            if (!await _confirmDividend(dividend)) {
              if (mounted) setState(() => _status = 'Nothing was saved.');
              return;
            }
            final note = [
              'Gross dividend LKR ${formatCents(dividend.grossCents)}',
              'AIT withheld LKR ${formatCents(dividend.taxCents)}',
              'Net received LKR ${formatCents(dividend.netCents)}',
              if (dividend.shareCount != null) 'Shares ${dividend.shareCount}',
              if (dividend.perShareCents != null) 'Per share LKR ${formatCents(dividend.perShareCents!)}',
              if (dividend.paymentMethod != null) 'Method ${dividend.paymentMethod}',
              if (dividend.bank != null) 'Bank ${dividend.bank}',
              if (dividend.bankReference != null) 'Reference ${dividend.bankReference}',
            ].join('; ');
            await widget.store.save(Entry(
              id: id,
              isIncome: true,
              amountCents: dividend.netCents,
              category: 'Dividends',
              date: formatDate(dividend.paymentDate),
              taxCents: dividend.taxCents,
              note: dividend.issuer + ' · ' + note,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ));
            await _load();
            if (mounted) setState(() {
              _unreadText = '';
              _status = 'Dividend income saved. Net cash is recorded as income and AIT is retained separately for tax reporting.';
            });
            return;
          }

          final statement = parseStatement(text);
          if (statement == null || !statement.balanced) {
            setState(() {
              _unreadText = text;
              _status = statement == null
                  ? 'This statement layout is not known yet. Nothing was saved.'
                  : '${statement.account}: the ${statement.lines.length} lines read do '
                      'not add up to the bank\'s own totals, so nothing was saved.';
            });
            return;
          }
          final plan =
              planImport(statement, await widget.store.all(), await widget.store.links());
          if (!await _confirm(statement, plan)) {
            if (mounted) setState(() => _status = 'Nothing was saved.');
            return;
          }
          await widget.store.applyImport(plan);
          final due = statement.due;
          final today = DateTime.now();
          if (due != null && due.daysLeft(today) >= 0) await widget.store.addDueIfNew(due);
          if (!mounted) return;
          setState(() {
            _unreadText = '';
            _status = '${statement.account}: totals checked. '
                '${plan.records.length} added, ${plan.count('matched')} matched, '
                '${plan.count('transfer')} own transfers, ${plan.count('ask')} to answer'
                '${plan.alreadyKnown > 0 ? ', ${plan.alreadyKnown} seen before' : ''}.';
          });
        } finally {
          await _channel.invokeMethod('forget');
        }
      });

  Future<bool> _confirmDividend(DividendAdvice advice) async {
    if (!mounted) return false;
    final yes = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Confirm dividend income'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(shrinkWrap: true, children: [
            Text(advice.issuer, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('Payment date: ${formatDate(advice.paymentDate)}'),
            const Divider(),
            Text('Gross dividend: LKR ${formatCents(advice.grossCents)}'),
            Text('AIT withheld: LKR ${formatCents(advice.taxCents)}'),
            Text('Net cash received: LKR ${formatCents(advice.netCents)}'),
            if (advice.shareCount != null) Text('Shares: ${advice.shareCount}'),
            if (advice.perShareCents != null)
              Text('Dividend per share: LKR ${formatCents(advice.perShareCents!)}'),
            if (advice.paymentMethod != null) Text('Payment method: ${advice.paymentMethod}'),
            if (advice.bank != null) Text('Bank: ${advice.bank}'),
            if (advice.bankReference != null) Text('Bank reference: ${advice.bankReference}'),
            const SizedBox(height: 12),
            const Text('The app saves net cash received as income and stores AIT separately. Personal account numbers, NIC, TIN and address details are not saved. Check the original PDF before confirming.'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm income')),
        ],
      ),
    );
    return yes == true;
  }

  /// Shows what would be saved. Totals prove the amounts, not the dates or
  /// shop names, so the user looks before anything is stored.
  Future<bool> _confirm(Statement statement, ImportPlan plan) async {
    if (!mounted) return false;
    var spent = 0;
    var received = 0;
    for (final e in plan.records) {
      if (e.isIncome) {
        received += e.amountCents;
      } else {
        spent += e.amountCents;
      }
    }
    final yes = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Check before saving'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              Text('${statement.account}\n'
                  '${plan.records.length} new records\n'
                  'Spending LKR ${formatCents(spent)}\n'
                  'Money in LKR ${formatCents(received)}\n'
                  '${plan.count('matched')} matched, ${plan.count('transfer')} own transfers, '
                  '${plan.count('ask')} to answer'),
              const Divider(),
              for (final e in plan.records)
                Text('${e.date}  ${e.isIncome ? '+' : '−'}${formatCents(e.amountCents)}  '
                    '${e.note}'),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
        ],
      ),
    );
    return yes == true;
  }

  Future<void> _copyText() async {
    await Clipboard.setData(ClipboardData(text: mask(_unreadText)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Copied with long numbers hidden. Remove names and addresses '
            'before sharing.')));
  }

  Future<String?> _chooseCategory(List<String> categories, String first) => showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Category'),
          children: [
            for (final c in [first, ...categories.where((c) => c != first)])
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, c),
                child: Text(c),
              ),
          ],
        ),
      );

  /// Records this line could be: same amount, close in time, not used yet.
  List<Entry> _sameAmount(Link link) {
    final used = {for (final l in _links) l.entryId};
    final date = DateTime.parse(link.date);
    return _records
        .where((e) =>
            e.isIncome == link.moneyIn &&
            e.amountCents == link.cents &&
            !used.contains(e.id) &&
            DateTime.parse(e.date).difference(date).inDays.abs() <= 7)
        .toList();
  }

  Future<void> _answer(Link link) async {
    if (_busy) return;
    final choice = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text('LKR ${formatCents(link.cents)} ${link.moneyIn ? 'in' : 'out'}'),
              subtitle: Text('${link.date} · ${link.account}\n${link.description}'),
            ),
            const Divider(),
            for (final e in _sameAmount(link))
              ListTile(
                leading: const Icon(Icons.link),
                title: Text('Same as: ${e.category}'),
                subtitle: Text('${e.date} ${e.note}'),
                onTap: () => Navigator.pop(context, e),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: Text(link.moneyIn ? 'It is income' : 'It is spending'),
              onTap: () => Navigator.pop(context, 'add'),
            ),
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: const Text('My own money moving'),
              subtitle: const Text('Own account or card payment. Not counted.'),
              onTap: () => Navigator.pop(context, 'transfer'),
            ),
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Leave it out'),
              onTap: () => Navigator.pop(context, 'ignored'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice is Entry) {
      await _run(() => widget.store.saveLink(link.change('matched', choice.id)));
      return;
    }
    String? category;
    if (choice == 'add') {
      category = await _chooseCategory(
          link.moneyIn ? incomeCategories : expenseCategories, link.defaultCategory());
      if (category == null) return;
    }
    await _run(() async {
      // The same answer covers other lines to or from the same place.
      final alike = [
        link,
        ..._links.where((l) => l.id != link.id && l.status == 'ask' && sameKind(link, l)),
      ];
      for (final l in alike) {
        if (choice == 'add') {
          await widget.store
              .saveLink(l.change('added', l.id), add: l.toEntry(category: category));
        } else {
          await widget.store.saveLink(l.change(choice as String));
        }
      }
      if (mounted) {
        setState(() => _status = alike.length > 1
            ? 'Saved for ${alike.length} lines with the same details.'
            : 'Saved.');
      }
    });
  }

  Future<void> _undo(Link link) async {
    final removes = link.entryId == link.id;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Undo this?'),
        content: Text(removes
            ? 'The record this statement added will be removed, with any changes you '
                'made to it. The line goes back to your questions.'
            : 'The line goes back to your questions. Your own records stay.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Undo')),
        ],
      ),
    );
    if (yes == true) await _run(() => widget.store.undoLink(link));
  }

  Widget _tile(Link link) {
    final asking = link.status == 'ask';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${link.moneyIn ? '+' : '−'} LKR ${formatCents(link.cents)}'
          '  ·  ${link.description}'),
      subtitle: Text([
        link.date,
        link.account,
        if (!asking) _labels[link.status] ?? link.status,
      ].join('  ·  ')),
      trailing: asking
          ? const Icon(Icons.help_outline)
          : IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo),
              onPressed: _busy ? null : () => _undo(link),
            ),
      onTap: asking ? () => _answer(link) : null,
    );
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );

  @override
  Widget build(BuildContext context) {
    final asking = _links.where((l) => l.status == 'ask').toList();
    final done = _links.where((l) => l.status != 'ask').toList();
    final rows = <Widget>[
      Text(_status),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: _busy ? null : _import,
        child: Text(_busy ? 'Please wait…' : 'Choose statement or dividend PDF'),
      ),
      const SizedBox(height: 6),
      const Text('Bank statements, dividend payment advice and warrants are read locally. Password-protected PDFs require a password at import. Dividend income is previewed before saving; personal account and identity details are not retained.'),
      if (_savedPasswords > 0)
        TextButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                    await _channel.invokeMethod('forgetPasswords');
                    if (mounted) setState(() => _status = 'Saved passwords removed.');
                  }),
          child: Text('Forget saved passwords ($_savedPasswords)'),
        ),
      if (_unreadText.isNotEmpty)
        OutlinedButton(onPressed: _copyText, child: const Text('Copy text for checking')),
      if (asking.isNotEmpty) _heading('Needs your answer (${asking.length})'),
      for (final l in asking) _tile(l),
      if (done.isNotEmpty) _heading('Done automatically or answered (${done.length})'),
      for (final l in done) _tile(l),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Bank statements')),
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i],
      ),
    );
  }
}
