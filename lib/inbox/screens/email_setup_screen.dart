import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/design.dart';
import '../../core/lock.dart';

/// How to install the Google script, with buttons that copy its two files.
class EmailSetupScreen extends StatefulWidget {
  const EmailSetupScreen({super.key});

  @override
  State<EmailSetupScreen> createState() => _EmailSetupScreenState();
}

class _EmailSetupScreenState extends State<EmailSetupScreen> {
  /// Files copied so far, so the button says so after the message has gone.
  final _copied = <String>{};

  static const _steps = [
    'In Chrome open script.google.com, turn on "Desktop site" and press New project.',
    'Project Settings (gear): tick Show "appsscript.json" manifest file in editor.',
    'Copy the settings file below. In the editor, replace everything in appsscript.json with it.',
    'Copy the script below. Replace everything in Code.gs with it and press Save.',
    'Choose the function setup and press Run.',
    'Google warns the app is unverified because it is your own: Advanced, Go to the project, Allow.',
    'The log counts the emails of each sender. 0 means that sender sent nothing in 35 days.',
    'For older mail, choose importHistory and press Run once. It carries on by itself.',
    'Back here, press Import email file: Drive, folder Finance Email, finance-email.json.',
  ];

  Future<void> _copy(String name) async {
    try {
      await copyPrivately(await rootBundle.loadString('tool/email_export/$name'));
      if (mounted) setState(() => _copied.add(name));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not copy: $error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Set up email import')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Once for each person, about 10 minutes. The script runs in your own Google '
                'account, can only read mail, and checks every hour.'),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => _copy('appsscript.json'),
              icon: const Icon(Icons.copy_rounded),
              label: Text(_copied.contains('appsscript.json') ? 'Settings file copied' : 'Copy settings file'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => _copy('Code.gs'),
              icon: const Icon(Icons.copy_rounded),
              label: Text(_copied.contains('Code.gs') ? 'Script copied' : 'Copy script'),
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < _steps.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
                title: Text(_steps[i]),
              ),
            const SizedBox(height: 8),
            const Text(
                'The files in Drive are not encrypted: turn on 2-step verification. '
                'To stop a sender, label one of their emails NRF in Gmail. '
                'To stop everything, delete the script project and the Drive folder.',
                style: TextStyle(color: mutedTone, height: 1.45)),
          ],
        ),
      );
}
