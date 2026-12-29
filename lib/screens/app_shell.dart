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
  final Set<int> _visited = {0};

  @override
  Widget build(BuildContext context) {
    final pages = [
      _visited.contains(0) ? HomeScreen(store: widget.store) : const SizedBox.shrink(),
      _visited.contains(1) ? TransactionsScreen(store: widget.store) : const SizedBox.shrink(),
      _visited.contains(2) ? MessageIntelligenceScreen(store: widget.store) : const SizedBox.shrink(),
      _visited.contains(3) ? ReportsScreen(store: widget.store) : const SizedBox.shrink(),
      _visited.contains(4) ? MoreScreen(store: widget.store) : const SizedBox.shrink(),
    ];

    return Scaffold(
      body: IndexedStack(index: _selected, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected,
        onDestinationSelected: (index) => setState(() {
          _selected = index;
          _visited.add(index);
        }),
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
