import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'security/android_secure_value_store.dart';
import 'security/device_key_vault.dart';

import 'screens/app_shell.dart';
import 'workspace/device_identity_vault.dart';
import 'store.dart';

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
  static const _smsChannel = MethodChannel('finance/sms');
  final _passphrase = TextEditingController();
  final _confirmation = TextEditingController();
  late final DeviceKeyVault _vault;
  Store? _store;
  Object? _error;
  bool _opening = true;
  bool _hasEnvelope = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _vault = DeviceKeyVault(AndroidSecureValueStore());
    _checkRecoverySetup();
  }

  Future<void> _checkRecoverySetup() async {
    try {
      final configured = await _vault.hasRecoveryEnvelope();
      if (!mounted) return;
      setState(() { _hasEnvelope = configured; _opening = false; });
    } catch (error) {
      if (!mounted) return;
      setState(() { _error = error; _opening = false; });
    }
  }

  Future<void> _unlock() async {
    if (_busy) return;
    final passphrase = _passphrase.text;
    if (passphrase.trim().length < 12) {
      setState(() => _error = 'Use a recovery passphrase between 12 and 1024 characters.');
      return;
    }
    if (!_hasEnvelope && passphrase != _confirmation.text) {
      setState(() => _error = 'The passphrases do not match.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final lockRemaining = await _vault.unlockLockRemaining();
      if (lockRemaining != null) {
        if (mounted) setState(() { _busy = false; _error = 'Too many incorrect attempts. Try again in ${lockRemaining.inSeconds + 1} seconds.'; });
        return;
      }
      final creatingEnvelope = !_hasEnvelope;
      final key = await _vault.initialise(passphrase);
      if (creatingEnvelope) await _showRecoveryEnvelope();
      await _smsChannel.invokeMethod<void>(
        'setDatabaseKey', {'key': base64Encode(key)},
      );
      await _vault.clearUnlockFailures();
      final store = await Store.open(dataKey: key);
      try {
        final identity = await DeviceIdentityVault(AndroidSecureValueStore())
            .getOrCreate(deviceId: store.workspace.deviceId);
        await store.registerDeviceIdentity(identity);
      } catch (_) {
        await store.close();
        rethrow;
      }
      if (!mounted) { await store.close(); return; }
      _passphrase.clear();
      _confirmation.clear();
      setState(() { _store = store; _busy = false; });
    } catch (error) {
      if (error is InvalidRecoveryPassphrase) {
        await _vault.recordFailedUnlock();
      }
      if (!mounted) return;
      setState(() { _error = error is InvalidRecoveryPassphrase ? 'Incorrect recovery passphrase.' : error; _busy = false; });
    }
  }

  Future<void> _showRecoveryEnvelope() async {
    final envelope = await _vault.recoveryEnvelopeJson();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Save your recovery envelope'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Keep this encrypted envelope separately from your recovery passphrase. It is only the key-recovery material; it does not back up your database. Until encrypted backup is implemented, losing or uninstalling this app can still result in lost records. Do not publish the envelope.'),
            const SizedBox(height: 12),
            SelectableText(envelope, style: const TextStyle(fontSize: 11)),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: envelope));
              if (dialogContext.mounted) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('Recovery envelope copied. Store it somewhere secure.')),
                );
              }
            },
            child: const Text('Copy envelope'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('I have saved it'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _passphrase.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    if (store != null) return FinanceApp(store: store);
    return MaterialApp(
      title: 'Finance App',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF087F8C)),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: _opening
                    ? const Column(mainAxisSize: MainAxisSize.min, children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Preparing secure storage…'),
                      ])
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Icon(Icons.lock_outline_rounded, size: 52),
                          const SizedBox(height: 16),
                          Text(
                            _hasEnvelope ? 'Unlock your finance app' : 'Create your recovery passphrase',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _hasEnvelope
                                ? 'Enter your recovery passphrase to unlock your encrypted financial database.'
                                : 'This passphrase protects your database recovery key. Store it safely. If you lose it and your device key is unavailable, your records cannot be recovered.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          TextField(
                            controller: _passphrase,
                            obscureText: true,
                            maxLength: 1024,
                            enableSuggestions: false,
                            autocorrect: false,
                            decoration: const InputDecoration(labelText: 'Recovery passphrase'),
                            onSubmitted: (_) => _hasEnvelope ? _unlock() : null,
                          ),
                          if (!_hasEnvelope) ...[
                            const SizedBox(height: 12),
                            TextField(
                              controller: _confirmation,
                              obscureText: true,
                              maxLength: 1024,
                              enableSuggestions: false,
                              autocorrect: false,
                              decoration: const InputDecoration(labelText: 'Confirm passphrase'),
                            ),
                          ],
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text('$_error', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                          ],
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _busy ? null : _unlock,
                            child: Text(_busy ? 'Unlocking…' : _hasEnvelope ? 'Unlock' : 'Create secure storage'),
                          ),
                          if (_busy) const Padding(
                            padding: EdgeInsets.only(top: 16),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ],
                      ),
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
    const teal = Color(0xFF087F8C);
    const ink = Color(0xFF172B4D);
    const canvas = Color(0xFFF5F7FA);
    final scheme = ColorScheme.fromSeed(seedColor: teal, brightness: Brightness.light);
    return MaterialApp(
      title: 'Finance App',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: canvas,
        appBarTheme: const AppBarTheme(
          backgroundColor: canvas,
          foregroundColor: ink,
          elevation: 0,
          titleTextStyle: TextStyle(color: ink, fontSize: 21, fontWeight: FontWeight.w800),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFE9EEF3)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF7F9FB),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFE3E9EF)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: teal, width: 1.5),
          ),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: teal,
          foregroundColor: Colors.white,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: FinanceShell(store: store),
    );
  }
}
