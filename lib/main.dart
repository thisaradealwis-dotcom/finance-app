import 'package:flutter/material.dart';

import 'core/design.dart';
import 'core/lock.dart';
import 'core/screens/app_shell.dart';
import 'core/store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FinanceBootstrap());
}

/// Opens the local database with a recoverable startup state. A temporary
/// storage or migration error should not leave the user with a blank crash.
class FinanceBootstrap extends StatefulWidget {
  const FinanceBootstrap({super.key});

  @override
  State<FinanceBootstrap> createState() => _FinanceBootstrapState();
}

class _FinanceBootstrapState extends State<FinanceBootstrap> {
  Store? _store;
  Object? _error;
  bool _opening = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
  }

  Future<void> _openStore() async {
    // Two openings at once could both try to encrypt an old database.
    if (_busy || _store != null) return;
    _busy = true;
    if (mounted) {
      setState(() {
        _opening = true;
        _error = null;
      });
    }
    try {
      final store = await Store.open();
      if (!mounted) {
        await store.close();
        return;
      }
      setState(() {
        _store = store;
        _opening = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _opening = false;
      });
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    return MaterialApp(
      builder: (context, child) => LockGate(
        child: child!,
        onUnlocked: () { _openStore(); },
      ),
      title: 'Finance App',
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: store != null ? FinanceApp(store: store) : Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: _opening
                  ? const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Preparing your finance records…'),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.storage_rounded, size: 48),
                        const SizedBox(height: 16),
                        const Text(
                          'Your records could not be opened.',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'The app has not intentionally deleted your records. Do not uninstall it while troubleshooting. Check available device storage and retry. Details: $_error',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: _openStore,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class FinanceApp extends StatelessWidget {
  const FinanceApp({super.key, required this.store});

  final Store store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Finance App',
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: FinanceShell(store: store),
    );
  }
}
