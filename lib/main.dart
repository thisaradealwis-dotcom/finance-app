import 'package:flutter/material.dart';

import 'screens/home.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await Store.open();
  runApp(FinanceApp(store: store));
}

class FinanceApp extends StatelessWidget {
  const FinanceApp({super.key, required this.store});

  final Store store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Finance App',
      theme: ThemeData(colorSchemeSeed: Colors.teal),
      home: HomeScreen(store: store),
    );
  }
}
