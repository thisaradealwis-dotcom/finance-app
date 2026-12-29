import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../store.dart';
import 'complete_modules.dart';
import 'feature_screens.dart';
import 'email_screen.dart';
import 'home.dart';

/// Primary navigation for the complete personal finance workspace.
class FinanceShell extends StatefulWidget {
  const FinanceShell({super.key, required this.store});
  final Store store;

  @override
  State<FinanceShell> createState() => _FinanceShellState();
}

class _FinanceShellState extends State<FinanceShell> {
  static const _shareChannel = MethodChannel('finance/share');
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'sharedEmail' && call.arguments is String) {
        _openSharedEmail(call.arguments as String);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeInitialShare());
  }

  Future<void> _takeInitialShare() async {
    try {
      final text = await _shareChannel.invokeMethod<String>('takeInitial');
      if (text != null && mounted) _openSharedEmail(text);
    } on PlatformException {
      // A missing or malformed share must not prevent normal app startup.
    } on MissingPluginException {
      // Non-Android targets keep the manual-paste workflow.
    }
  }

  void _openSharedEmail(String text) {
    if (!mounted || text.isEmpty || text.length > 100000) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EmailScreen(store: widget.store, initialText: text),
    ));
    _shareChannel.invokeMethod<void>('acknowledge').catchError((_) {});
  }

  @override
  void dispose() {
    _shareChannel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(store: widget.store),
      TransactionsScreen(store: widget.store),
      MessageIntelligenceScreen(store: widget.store),
      ReportsScreen(store: widget.store),
      MoreScreen(store: widget.store),
    ];

    return Scaffold(
      body: pages[_selected],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected,
        onDestinationSelected: (index) => setState(() => _selected = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.space_dashboard_outlined),
            selectedIcon: Icon(Icons.space_dashboard_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'Activity',
          ),
          NavigationDestination(
            icon: Icon(Icons.sms_outlined),
            selectedIcon: Icon(Icons.sms_rounded),
            label: 'Messages',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart_rounded),
            label: 'Reports',
          ),
          NavigationDestination(
            icon: Icon(Icons.grid_view_outlined),
            selectedIcon: Icon(Icons.grid_view_rounded),
            label: 'More',
          ),
        ],
      ),
    );
  }
}
