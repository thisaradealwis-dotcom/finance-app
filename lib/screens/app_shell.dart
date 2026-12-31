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

class _FinanceShellState extends State<FinanceShell> with WidgetsBindingObserver {
  static const _shareChannel = MethodChannel('finance/share');
  int _selected = 0;
  final Set<int> _visitedTabs = {0};
  bool _openingSharedEmail = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'sharedEmail' && call.arguments is String) {
        await _openSharedEmail(call.arguments as String);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeInitialShare());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android can deliver ACTION_SEND while Flutter is resuming. Re-check the
    // native pending slot after resume so a callback racing engine startup is
    // not lost. The native slot is cleared only by takeInitial/acknowledge.
    if (state == AppLifecycleState.resumed) {
      _takeInitialShare();
    }
  }

  Future<void> _takeInitialShare() async {
    try {
      final text = await _shareChannel.invokeMethod<String>('takeInitial');
      if (text != null && mounted) await _openSharedEmail(text);
    } on PlatformException {
      // A missing or malformed share must not prevent normal app startup.
    } on MissingPluginException {
      // Non-Android targets keep the manual-paste workflow.
    }
  }

  Future<void> _openSharedEmail(String text) async {
    if (!mounted || text.isEmpty || text.length > 100000 || _openingSharedEmail) return;
    _openingSharedEmail = true;
    try {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => EmailScreen(store: widget.store, initialText: text),
      ));
    } finally {
      _openingSharedEmail = false;
      try {
        await _shareChannel.invokeMethod<void>('acknowledge');
      } on PlatformException {
        // The user can still use the manual-paste workflow.
      } on MissingPluginException {
        // Non-Android targets have no native share channel.
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shareChannel.setMethodCallHandler(null);
    super.dispose();
  }

  Widget _pageForIndex(int index) => switch (index) {
    0 => HomeScreen(store: widget.store),
    1 => TransactionsScreen(store: widget.store),
    2 => MessageIntelligenceScreen(store: widget.store),
    3 => ReportsScreen(store: widget.store),
    _ => MoreScreen(store: widget.store),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selected,
        children: List<Widget>.generate(
          5,
          (index) => _visitedTabs.contains(index)
              ? TickerMode(
                  enabled: index == _selected,
                  child: _pageForIndex(index),
                )
              : const SizedBox.shrink(),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected,
        onDestinationSelected: (index) {
          if (index == _selected) return;
          HapticFeedback.selectionClick();
          setState(() {
            _visitedTabs.add(index);
            _selected = index;
          });
        },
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
