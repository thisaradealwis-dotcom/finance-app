import 'package:flutter/material.dart';

import '../core/design.dart';
import '../core/files.dart';
import '../core/store.dart';
import 'backup_actions.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, required this.store});
  final Store store;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  int _last = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final last = await lastBackupMillis();
    if (mounted) setState(() => _last = last);
  }

  Widget _action(IconData icon, String title, String detail, Future<void> Function() run) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Card(
          child: ListTile(
            leading: Icon(icon, color: brand),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(detail),
            onTap: () async {
              await run();
              if (mounted) await _load();
            },
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Backup and export')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_last == 0
                ? 'No backup file yet.'
                : 'Last backup file: ${DateTime.fromMillisecondsSinceEpoch(_last).toString().substring(0, 10)}'),
            const SizedBox(height: 12),
            _action(Icons.save_alt_rounded, 'Save a backup file',
                'Choose Google Drive to keep a copy away from the phone',
                () => saveBackup(context, widget.store)),
            _action(Icons.restore_rounded, 'Restore a backup file',
                'Newer changes on this phone are kept',
                () => restoreFile(context, widget.store)),
            _action(Icons.table_view_outlined, 'Copy spreadsheet (CSV)',
                'All records, to paste into a spreadsheet for your tax work',
                () => copyCsv(context, widget.store)),
            const SizedBox(height: 8),
            const Text(
                'Backup files are not encrypted. They hold records, bill photos and your settings. '
                'Statement passwords are not included.',
                style: TextStyle(color: mutedTone, height: 1.45)),
          ],
        ),
      );
}
