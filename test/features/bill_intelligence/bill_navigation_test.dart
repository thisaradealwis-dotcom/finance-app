import 'dart:io';

import 'package:finance_app/screens/complete_modules.dart';
import 'package:finance_app/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as sqlcipher;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

void main() {
  late sqlcipher.Database database;
  late Directory billDirectory;
  late Store store;

  setUpAll(ffi.sqfliteFfiInit);

  setUp(() async {
    database = await ffi.databaseFactoryFfi.openDatabase(ffi.inMemoryDatabasePath);
    billDirectory = await Directory.systemTemp.createTemp('bill-nav-test-');
    store = Store.testing(database, billDirectory);
  });

  tearDown(() async {
    await store.close();
    await billDirectory.delete(recursive: true);
  });

  testWidgets('More menu opens bill photo capture flow', (tester) async {
    await tester.pumpWidget(MaterialApp(home: MoreScreen(store: store)));

    expect(find.text('Scan a bill'), findsOneWidget);
    await tester.tap(find.text('Scan a bill'));
    await tester.pumpAndSettle();

    expect(find.text('Take photo'), findsOneWidget);
    expect(find.text('Choose photo'), findsOneWidget);
    expect(find.text('Bill language'), findsOneWidget);
  });
}
