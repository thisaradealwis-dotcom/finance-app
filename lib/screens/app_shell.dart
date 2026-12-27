import 'package:flutter/material.dart';

import '../store.dart';
import 'complete_modules.dart';
import 'feature_screens.dart';
import 'home.dart';

/// Primary navigation for the complete personal finance workspace.
class FinanceShell extends StatefulWidget {
  const FinanceShell({super.key, required this.store});
  final Store store;

  @override
  State<FinanceShell> createState() => _FinanceShellState();
}

class _FinanceShellState extends State<FinanceShell> {
  int _selected = 0;

  late final List<Widget> _pages = [
    HomeScreen(store: widget.store),
    TransactionsScreen(store: widget.store),
    MessageIntelligenceScreen(store: widget.store),
    ReportsScreen(store: widget.store),
    MoreScreen(store: widget.store),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selected,
        children: [
          for (var index = 0; index < _pages.length; index++)
            _LazyTab(active: _selected == index, child: _pages[index]),
        ],
      ),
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

/// Builds a tab only when first selected, then keeps its state while hidden.
/// This avoids loading every data-heavy screen at startup and preserves filters,
/// scroll positions and in-progress screen state when switching tabs.
class _LazyTab extends StatefulWidget {
  const _LazyTab({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_LazyTab> createState() => _LazyTabState();
}

class _LazyTabState extends State<_LazyTab> {
  late bool _built = widget.active;

  @override
  void didUpdateWidget(covariant _LazyTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active) _built = true;
  }

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: !widget.active,
      child: _built ? widget.child : const SizedBox.shrink(),
    );
  }
}
