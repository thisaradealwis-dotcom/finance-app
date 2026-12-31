import 'package:flutter/material.dart';

import 'lock.dart';
import 'screens/app_shell.dart';
import 'store.dart';
import 'theme_controller.dart';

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

  @override
  void initState() {
    super.initState();
  }

  Future<void> _openStore() async {
    if (mounted) {
      setState(() {
        _opening = true;
        _error = null;
      });
    }
    try {
      final store = await Store.open();
      await AppThemeController.load(store);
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
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    return MaterialApp(
      builder: (context, child) => LockGate(
        child: child!,
        onUnlocked: _openStore,
        onLocked: () async {
          final current = _store;
          if (current == null) return;
          setState(() {
            _store = null;
            _opening = false;
          });
          await current.close();
        },
      ),
      title: 'Finance App',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF087F8C)),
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
                          safeStartupErrorMessage(_error!),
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
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppThemeController.mode,
      builder: (context, selectedThemeMode, _) => MaterialApp(
      title: 'Finance App',
      debugShowCheckedModeBanner: false,
      themeMode: selectedThemeMode,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        visualDensity: VisualDensity.standard,
        scaffoldBackgroundColor: canvas,
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.all(12)),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: canvas,
          foregroundColor: ink,
          elevation: 0,
          titleTextStyle: TextStyle(color: ink, fontSize: 21, fontWeight: FontWeight.w800),
        ),
        dialogTheme: DialogThemeData(
          shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(24)),
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 1,
          shadowColor: const Color(0x100D2638),
          margin: EdgeInsets.zero,
          shape: ContinuousRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFE9EEF3)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF7F9FB),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFE3E9EF)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: teal, width: 1.5),
          ),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: teal,
          foregroundColor: Colors.white,
          extendedPadding: EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            tapTargetSize: MaterialTapTargetSize.padded,
            shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(16)),
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            tapTargetSize: MaterialTapTargetSize.padded,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            minimumSize: const Size(64, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: teal, brightness: Brightness.dark),
        visualDensity: VisualDensity.standard,
        scaffoldBackgroundColor: const Color(0xFF10171D),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.all(12)),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF10171D),
          foregroundColor: Color(0xFFF1F5F8),
          elevation: 0,
        ),
        dialogTheme: DialogThemeData(
          shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(24)),
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF18232B),
          elevation: 1,
          shadowColor: Colors.black26,
          margin: EdgeInsets.zero,
          shape: ContinuousRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFF2B3943)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF202D36),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFF34444F)),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            tapTargetSize: MaterialTapTargetSize.padded,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            minimumSize: const Size(64, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
        ),
      ),
      home: FinanceShell(store: store),
      ),
    );
  }
}
/// Converts startup failures to a short allowlisted message. Arbitrary native
/// exception text, paths, database contents and platform details are never
/// rendered in the UI.
String safeStartupErrorMessage(Object error) {
  const safeMessages = <String>{
    'The encrypted database failed integrity validation.',
    'Set a secure device PIN, pattern or password before opening financial records.',
    'Authentication was cancelled. Your financial database remains locked.',
    'This installation has an existing database that requires the approved encrypted migration. No records were changed.',
    'The encrypted database key is unavailable. No replacement key was created.',
    'The encrypted database is missing. The app did not create an empty replacement.',
    'The encrypted database could not be unlocked. No records were changed.',
  };
  if (error is StateError) {
    final message = error.message;
    if (safeMessages.contains(message)) return message;
  }
  return 'The app could not open its encrypted records. Your existing data has not intentionally been deleted. Do not uninstall the app while troubleshooting.';
}
