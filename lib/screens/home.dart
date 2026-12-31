import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/interaction.dart';

import '../backup.dart';
import '../backup_bundle.dart';
import '../encrypted_backup_restorer.dart';
import '../entry.dart';
import '../lock.dart';
import '../export.dart';
import '../files.dart';
import '../reminders.dart';
import '../store.dart';
import 'dues_screen.dart';
import 'entry_form.dart';
import 'sms_screen.dart';
import 'family_sharing_setup_screen.dart';
import 'statement_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});
  final Store store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _teal = Color(0xFF087F8C);

  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Entry> _entries = [];
  final Map<String, List<Entry>> _monthCache = {};
  final Set<String> _loadedMonths = {};
  bool _loading = true;
  String? _error;
  int _lastBackup = 0;

  String get _monthKey => formatDate(_month).substring(0, 7);
  String get _monthLabel => '${_month.year} · ${_month.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final key = _monthKey;
    final cached = _monthCache[key];
    if (mounted) {
      setState(() {
        _loading = !_loadedMonths.contains(key);
        _error = null;
        if (cached != null) _entries = List<Entry>.of(cached);
      });
    }
    try {
      final entries = await widget.store.month(key);
      final lastBackup = await lastBackupMillis();
      // Bills may have come from SMS or a restore since the last look.
      await syncReminders(widget.store);
      if (mounted && key == _monthKey) {
        setState(() {
          _monthCache[key] = List<Entry>.unmodifiable(entries);
          _loadedMonths.add(key);
          _entries = entries;
          _lastBackup = lastBackup;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted && key == _monthKey) {
        setState(() {
          _error = 'Could not refresh records. Previously loaded records remain visible.';
          _loading = false;
        });
      }
    }
  }

  void _moveMonth(int step) {
    final next = DateTime(_month.year, _month.month + step);
    final key = formatDate(next).substring(0, 7);
    setState(() {
      _month = next;
      _entries = List<Entry>.of(_monthCache[key] ?? const <Entry>[]);
      _loading = !_loadedMonths.contains(key);
      _error = null;
    });
    _load();
  }

  Future<void> _openForm([Entry? entry]) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EntryForm(store: widget.store, entry: entry),
    ));
    if (mounted) await _load();
  }

  Future<void> _openSms() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SmsScreen(store: widget.store),
    ));
    if (mounted) await _load();
  }

  Future<void> _openStatements() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StatementScreen(store: widget.store),
    ));
    if (mounted) await _load();
  }

  Future<void> _openFamilyTransfer() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FamilySharingSetupScreen(store: widget.store),
    ));
    if (mounted) await _load();
  }

  Future<void> _openDues() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DuesScreen(store: widget.store),
    ));
    if (mounted) await _load();
  }

  Future<void> _export() async {
    try {
      final entries = await widget.store.all();
      await copyPrivately(toCsv(entries));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Copied ${entries.length} records. Paste them into a spreadsheet.'),
      ));
    } catch (_) {
      if (mounted) _say('Could not export records.');
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<String?> _askRecoveryPassphrase({required bool confirm}) async {
    final passphrase = TextEditingController();
    final confirmation = TextEditingController();
    String? errorText;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(confirm ? 'Protect your backup' : 'Unlock backup'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                confirm
                    ? 'Create a recovery passphrase with at least 12 characters. You will need this exact passphrase to restore the backup. It is not sent to any server.'
                    : 'Enter the exact recovery passphrase used when this backup was created.',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: passphrase,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Recovery passphrase'),
              ),
              if (confirm) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: confirmation,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Confirm passphrase'),
                ),
              ],
              if (errorText != null) ...[
                const SizedBox(height: 10),
                Text(errorText!, style: const TextStyle(color: Colors.red)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (passphrase.text.trim().length < 12) {
                  setDialogState(() => errorText = 'Use at least 12 characters.');
                  return;
                }
                if (confirm && passphrase.text != confirmation.text) {
                  setDialogState(() => errorText = 'The passphrases do not match.');
                  return;
                }
                Navigator.pop(dialogContext, passphrase.text);
              },
              child: Text(confirm ? 'Create backup' : 'Unlock'),
            ),
          ],
        ),
      ),
    );
    passphrase.dispose();
    confirmation.dispose();
    return result;
  }

  Future<void> _saveEncryptedBackup() async {
    final recoveryPassphrase = await _askRecoveryPassphrase(confirm: true);
    if (recoveryPassphrase == null) return;
    try {
      final backup = await widget.store.backup();
      final encrypted = await EncryptedBackupBundle.create(
        backup: backup,
        readAttachment: widget.store.readBillBytes,
        recoveryPassphrase: recoveryPassphrase,
      );
      final name = 'finance-backup-${formatDate(DateTime.now())}.finbackup';
      if (!await saveTextFile(name, utf8.decode(encrypted))) return;
      if (!mounted) return;
      _say('Encrypted backup saved. Keep the recovery passphrase somewhere safe; it cannot be reset by us.');
      await _load();
    } on FormatException catch (error) {
      if (mounted) _say(error.message);
    } catch (_) {
      if (mounted) _say('Could not create the encrypted backup. Your records were not changed.');
    }
  }

  Future<void> _verifyEncryptedBackup() async {
    try {
      final text = await openTextFile();
      if (text == null) return;
      final recoveryPassphrase = await _askRecoveryPassphrase(confirm: false);
      if (recoveryPassphrase == null) return;
      final bundle = await EncryptedBackupBundle.open(
        encryptedBundle: utf8.encode(text),
        recoveryPassphrase: recoveryPassphrase,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Backup verified'),
          content: Text(
            'Authentication and integrity checks passed. '
            '${bundle.backup.entries.length} records, '
            '${bundle.backup.dues.length} bills, and '
            '${bundle.attachments.length} bill photos were verified. '
            'No records on this phone have been changed by this verification.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } on FormatException {
      if (mounted) _say('The passphrase is incorrect or this backup is damaged. Nothing was changed.');
    } catch (_) {
      if (mounted) _say('Could not verify this backup. Nothing was changed.');
    }
  }

  Future<void> _restoreEncryptedBackup() async {
    try {
      final text = await openTextFile();
      if (text == null) return;
      final recoveryPassphrase = await _askRecoveryPassphrase(confirm: false);
      if (recoveryPassphrase == null) return;
      final bundle = await EncryptedBackupBundle.open(
        encryptedBundle: utf8.encode(text),
        recoveryPassphrase: recoveryPassphrase,
      );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Restore encrypted backup?'),
          content: Text(
            'Merge ${bundle.backup.entries.length} records, '
            '${bundle.backup.dues.length} bills, and '
            '${bundle.attachments.length} bill photos into this phone. '
            'Newer local records will be kept. Existing bill photos will not be overwritten.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Restore'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final changed = await EncryptedBackupRestorer.restore(
        store: widget.store,
        bundle: bundle,
      );
      if (!mounted) return;
      _say('Encrypted backup merged. $changed records were added or updated.');
      await _load();
    } on FormatException {
      if (mounted) _say('The passphrase is incorrect or the backup is damaged. Nothing was changed.');
    } catch (_) {
      if (mounted) _say('The encrypted backup could not be restored. Your existing records were kept.');
    }
  }

  Future<void> _restoreFile() async {
    try {
      final text = await openTextFile();
      if (text != null) await _restoreText(text);
    } catch (_) {
      if (mounted) _say('Could not open the selected backup file.');
    }
  }

  Future<void> _restoreText(String text) async {
    try {
      final backup = Backup.decode(text);
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Restore this backup?'),
          content: Text('${backup.entries.length} records and ${backup.dues.length} bills. '
              'Newer changes on this phone are kept. Bill photos are not included. The backup is plain text; keep it private.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Restore')),
          ],
        ),
      );
      if (yes != true) return;
      final changed = await widget.store.restore(backup);
      if (!mounted) return;
      _say('Restored $changed rows.');
      await _load();
    } on FormatException {
      if (mounted) _say('This is not a complete backup. Nothing was changed.');
    } catch (_) {
      if (mounted) _say('Could not restore the legacy backup. Your existing records were kept.');
    }
  }

  @override
  Widget build(BuildContext context) {
    var income = 0;
    var expense = 0;
    for (final e in _entries) {
      if (e.isIncome) { income += e.amountCents; } else { expense += e.amountCents; }
    }
    final balance = income - expense;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('My Finance'),
            Text('PERSONAL MONEY MANAGER', style: TextStyle(
              fontSize: 9, letterSpacing: 1.35, fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            )),
          ],
        ),
        actions: [
          IconButton(tooltip: 'Bills and due dates', icon: const Icon(Icons.event_note_rounded), onPressed: _openDues),
          IconButton(tooltip: 'Bank statements', icon: const Icon(Icons.upload_file_outlined), onPressed: _openStatements),
          IconButton(tooltip: 'Import from SMS', icon: const Icon(Icons.sms_outlined), onPressed: _openSms),
          IconButton(tooltip: 'Transfer to another phone', icon: const Icon(Icons.family_restroom_rounded), onPressed: _openFamilyTransfer),
          PopupMenuButton<String>(
            tooltip: 'Backup and export',
            icon: const Icon(Icons.more_vert),
            onSelected: (choice) {
              if (choice == 'csv') _export();
              if (choice == 'encrypted') _saveEncryptedBackup();
              if (choice == 'verifyEncrypted') _verifyEncryptedBackup();
              if (choice == 'restoreEncrypted') _restoreEncryptedBackup();
              if (choice == 'open') _restoreFile();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'encrypted', child: Text('Save encrypted backup')),
              PopupMenuItem(value: 'verifyEncrypted', child: Text('Verify encrypted backup')),
              PopupMenuItem(value: 'restoreEncrypted', child: Text('Restore encrypted backup')),
              PopupMenuItem(value: 'open', child: Text('Import legacy plain-text backup (unsafe)')),
              PopupMenuItem(value: 'csv', child: Text('Copy spreadsheet (CSV)')),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : _openForm,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add record'),
      ),
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragEnd: (details) {
            final speed = details.primaryVelocity ?? 0;
            if (speed.abs() > 250) _moveMonth(speed < 0 ? 1 : -1);
          },
          child: Column(
          children: [
            if (!_loading && _entries.isNotEmpty && backupIsOld(_lastBackup, DateTime.now()))
              ListTile(
                dense: true,
                leading: const Icon(Icons.warning_amber_rounded, color: Color(0xFFB26A00)),
                title: Text(_lastBackup == 0 ? 'No backup file yet' : 'Backup is over a week old'),
                trailing: TextButton(onPressed: _saveEncryptedBackup, child: const Text('Back up')),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text('MONTH OVERVIEW', style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.1,
                      )),
                      const Spacer(),
                      IconButton(tooltip: 'Previous month',
                        onPressed: () => _moveMonth(-1), icon: const Icon(Icons.chevron_left_rounded)),
                      Text(_monthLabel, style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface)),
                      IconButton(tooltip: 'Next month',
                        onPressed: () => _moveMonth(1), icon: const Icon(Icons.chevron_right_rounded)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF123B59), Color(0xFF087F8C)],
                        begin: Alignment.topLeft, end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [BoxShadow(
                        color: Color(0x22087F8C), blurRadius: 18, offset: Offset(0, 8),
                      )],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('RECORDED NET CASH FLOW', style: TextStyle(
                          color: Color(0xFFD6E9ED), fontSize: 10,
                          fontWeight: FontWeight.w800, letterSpacing: 1.3,
                        )),
                        const SizedBox(height: 8),
                        Text('LKR ${formatCents(balance)}', maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 18),
                        Row(children: [
                          Expanded(child: _metric('Income', income, Icons.south_west_rounded)),
                          Container(width: 1, height: 38, color: Colors.white24),
                          const SizedBox(width: 16),
                          Expanded(child: _metric('Expenses', expense, Icons.north_east_rounded)),
                        ]),
                        const SizedBox(height: 12),
                        const Text(
                          'Calculated from records entered in this app; not a bank-verified account balance.',
                          style: TextStyle(color: Color(0xFFD6E9ED), fontSize: 10, height: 1.35),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  Expanded(child: _quickAction('Add', Icons.add_rounded, _openForm)),
                  const SizedBox(width: 8),
                  Expanded(child: _quickAction('Bills', Icons.event_note_rounded, _openDues)),
                  const SizedBox(width: 8),
                  Expanded(child: _quickAction('Statement', Icons.upload_file_rounded, _openStatements)),
                  const SizedBox(width: 8),
                  Expanded(child: _quickAction('SMS', Icons.sms_outlined, _openSms)),
                ],
              ),
            ),
            Expanded(
              child: _loading && !_loadedMonths.contains(_monthKey)
                  ? _dashboardSkeleton()
                  : _error != null
                      ? Center(child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.error_outline_rounded, size: 40, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            const SizedBox(height: 12),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            OutlinedButton(onPressed: _load, child: const Text('Try again')),
                          ]),
                        ))
                      : RefreshIndicator(
                          onRefresh: () async {
                            HapticFeedback.lightImpact();
                            await _load();
                          },
                          child: _entries.isEmpty
                              ? ListView(
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.fromLTRB(20, 32, 20, 120),
                                  children: [_emptyState()],
                                )
                              : ListView(
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 112),
                                  children: [
                                    Row(children: [
                                      Text('Recent transactions', style: TextStyle(
                                        fontSize: 17, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface,
                                      )),
                                      const Spacer(),
                                      Text('${_entries.length} records', style: TextStyle(
                                        color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w600,
                                      )),
                                    ]),
                                    const SizedBox(height: 10),
                                    Card(child: Column(children: [
                                      for (var i = 0; i < _entries.length; i++) ...[
                                        _transactionTile(_entries[i]),
                                        if (i != _entries.length - 1)
                                          const Divider(height: 1, indent: 68, endIndent: 14),
                                      ],
                                    ])),
                                  ],
                                ),
                        ),
            ),
          ],
        )),
      ),
    );
  }

  Widget _dashboardSkeleton() => ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
    children: const [
      FinanceSkeleton(height: 18, width: 148),
      SizedBox(height: 12),
      FinanceSkeleton(height: 132),
      SizedBox(height: 20),
      FinanceSkeleton(height: 18, width: 170),
      SizedBox(height: 12),
      FinanceSkeleton(height: 74),
      SizedBox(height: 8),
      FinanceSkeleton(height: 74),
      SizedBox(height: 8),
      FinanceSkeleton(height: 74),
    ],
  );

  Widget _quickAction(String label, IconData icon, VoidCallback action) =>
      PressableSurface(
        onPressed: action,
        haptic: true,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 3),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: .45)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 21),
            const SizedBox(height: 4),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          ]),
        ),
      );

  Widget _metric(String label, int cents, IconData icon) => Row(children: [
    Container(
      width: 32, height: 32,
      decoration: BoxDecoration(color: Colors.white.withOpacity(0.15), borderRadius: BorderRadius.circular(10)),
      child: Icon(icon, size: 17, color: Colors.white),
    ),
    const SizedBox(width: 9),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: Color(0xFFD6E9ED), fontSize: 11)),
      const SizedBox(height: 2),
      Text('LKR ${formatCents(cents)}', maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
    ])),
  ]);

  Widget _transactionTile(Entry e) {
    final positive = e.isIncome;
    final color = positive ? const Color(0xFF16845B) : const Color(0xFFD45D55);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      leading: Container(
        width: 42, height: 42,
        decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(14)),
        child: Icon(positive ? Icons.south_west_rounded : Icons.north_east_rounded, color: color, size: 20),
      ),
      title: Text(e.category, style: TextStyle(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface)),
      subtitle: Text([e.date, if (e.note.isNotEmpty) e.note].join('  ·  '),
        maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (e.billFile.isNotEmpty)
          Padding(padding: const EdgeInsets.only(right: 5),
            child: Icon(Icons.receipt_long_rounded, size: 17, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        Text('${positive ? '+' : '−'} ${formatCents(e.amountCents)}',
          style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
      ]),
      onTap: () => _openForm(e),
    );
  }

  Widget _emptyState() => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
      child: Column(children: [
        Container(width: 68, height: 68,
          decoration: BoxDecoration(color: const Color(0xFFE5F3F3), borderRadius: BorderRadius.circular(22)),
          child: const Icon(Icons.account_balance_wallet_outlined, size: 34, color: _teal)),
        const SizedBox(height: 16),
        Text('Your month starts here', style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface, fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 7),
        Text(
          'Add your first income or expense to see your money clearly. You can also import eligible transactions from SMS.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.45, fontSize: 13),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(onPressed: _openForm, icon: const Icon(Icons.add_rounded),
          label: const Text('Add your first record')),
        const SizedBox(height: 8),
        TextButton.icon(onPressed: _openSms, icon: const Icon(Icons.sms_outlined),
          label: const Text('Import from SMS')),
      ]),
    ),
  );
}
