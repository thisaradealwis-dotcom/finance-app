import 'package:flutter/material.dart';

import 'database_storage.dart';
import 'lock.dart';
import 'screens/app_shell.dart';
import 'store.dart';

const _genericStartupError =
    'The app could not open its encrypted records. Do not uninstall the app or clear its data. Retry, and seek technical support if the problem continues.';

const _safeStartupDiagnostics = <String>{
  'Secure database key was not returned.',
  'Set a secure device PIN, pattern or password before opening financial records.',
  'Authentication was cancelled. Your financial database remains locked.',
  'This installation has an existing database that requires the approved encrypted migration. No records were changed.',
  'The encrypted database key is unavailable. No replacement key was created.',
  'The encrypted database is missing. The app did not create an empty replacement.',
  'The encrypted database could not be unlocked. No records were changed.',
  'Secure database migration state is unavailable.',
  'Secure database migration is unavailable on this build.',
  'Secure database setup could not be completed.',
  'Secure database setup is unavailable on this build.',
  'SQLCipher is not active. The financial database remains locked.',
  'The encrypted database failed integrity validation.',
  'A previous database migration needs recovery.',
  'The legacy database is unavailable. No new database was created.',
  'The legacy database format is not recognised.',
  'A legacy retention file already exists.',
  'SQLCipher is not active for the migration candidate.',
  'The encrypted database did not match the source snapshot.',
  'The encrypted database did not preserve the source version.',
  'The encrypted database did not preserve the source schema.',
  'The encrypted database did not preserve a source column.',
  'The encrypted database did not preserve source records.',
  'The encrypted database did not preserve source relationships.',
  'The encrypted database failed relationship validation.',
  'The staged legacy database failed integrity validation.',
  'Database integrity validation failed.',
  'A bill attachment reference is invalid.',
  'A bill attachment reference is not a regular file.',
  'The source database is unavailable.',
  'Conflicting database migration sidecars need recovery.',
  'Symbolic links are not allowed in bill storage.',
  'Conflicting bill-photo migration directories need manual recovery.',
  'Bill-photo storage contains an unsupported link.',
  'Bill-photo storage contains an unsafe path.',
  'Bill-photo encryption verification failed.',
  'The encrypted bill-photo directory does not match the original.',
  'An encrypted bill photo is missing.',
  'A bill photo is still stored without encryption.',
  'Encrypted bill-photo content does not match the original.',
};

String safeStartupErrorMessage(Object error) {
  if (error is InsufficientStorageException) return error.userMessage;
  if (error is StateError) {
    final message = error.message;
    if (message.isNotEmpty && _safeStartupDiagnostics.contains(message)) {
      return message;
    }
  }
  return _genericStartupError;
}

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
  bool _opening = true;
  int _storeGeneration = 0;
  String? _openError;

  @override
  void initState() {
    super.initState();
  }

  Future<void> _openStore() async {
    final generation = ++_storeGeneration;
    if (mounted) {
      setState(() {
        _opening = true;
        _openError = null;
      });
    }
    try {
      final store = await Store.open();
      if (!mounted || generation != _storeGeneration) {
        await store.close();
        return;
      }
      setState(() {
        _store = store;
        _opening = false;
      });
    } catch (error) {
      if (!mounted || generation != _storeGeneration) return;
      setState(() {
        _opening = false;
        _openError = safeStartupErrorMessage(error);
      });
    }
  }

  Future<void> _closeStore() async {
    ++_storeGeneration;
    final store = _store;
    if (!mounted) return;
    setState(() {
      _store = null;
      _opening = true;
    });
    if (store != null) await store.close();
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    return MaterialApp(
      builder: (context, child) => LockGate(
        child: child!,
        onUnlocked: _openStore,
        onLocked: _closeStore,
      ),
      title: 'Finance App',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF087F8C)),
      home: store != null
          ? FinanceApp(store: store)
          : Scaffold(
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
                          _openError ??
                              'The app has not intentionally deleted your records. Do not uninstall it or clear its data while troubleshooting. Check your device credential and available storage, then retry. If the problem continues, preserve the app installation and request technical support.',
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
