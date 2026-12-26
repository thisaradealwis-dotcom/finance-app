import 'package:flutter/material.dart';

import '../store.dart';
import 'feature_screens.dart';
import 'home.dart';
import 'sms_screen.dart';

/// Main A-E navigation shell. Each module keeps its own screen and data flow.
class FinanceShell extends StatefulWidget {
  const FinanceShell({super.key, required this.store});
  final Store store;

  @override
  State<FinanceShell> createState() => _FinanceShellState();
}

class _FinanceShellState extends State<FinanceShell> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(store: widget.store),
      SmsScreen(store: widget.store),
      StatementScreen(store: widget.store),
      AdvisorScreen(store: widget.store),
      FreedomScreen(store: widget.store),
    ];

    return Scaffold(
      body: IndexedStack(index: _selected, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selected,
        onDestinationSelected: (index) => setState(() => _selected = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: 'Track',
          ),
          NavigationDestination(
            icon: Icon(Icons.sms_outlined),
            selectedIcon: Icon(Icons.sms_rounded),
            label: 'Messages',
          ),
          NavigationDestination(
            icon: Icon(Icons.compare_arrows_outlined),
            selectedIcon: Icon(Icons.compare_arrows_rounded),
            label: 'Match',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome_rounded),
            label: 'Advisor',
          ),
          NavigationDestination(
            icon: Icon(Icons.flag_outlined),
            selectedIcon: Icon(Icons.flag_rounded),
            label: 'Freedom',
          ),
        ],
      ),
    );
  }
}
