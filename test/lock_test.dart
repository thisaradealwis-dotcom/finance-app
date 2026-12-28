import 'package:finance_app/lock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('finance/lock');
  var unlockAllowed = false;
  var openedAfterUnlock = false;

  setUp(() {
    unlockAllowed = false;
    openedAfterUnlock = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'state':
          return <String, bool>{'secure': true, 'on': true};
        case 'unlock':
          return unlockAllowed;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('normal app root remains covered until device unlock succeeds',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => LockGate(
          child: child!,
          onUnlocked: () => openedAfterUnlock = true,
        ),
        home: const Scaffold(body: Text('Sensitive finance records')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('My Finance is locked'), findsOneWidget);
    expect(find.text('Sensitive finance records'), findsNothing);
    expect(openedAfterUnlock, isFalse);

    unlockAllowed = true;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();

    expect(find.text('Sensitive finance records'), findsOneWidget);
    expect(find.text('My Finance is locked'), findsNothing);
    expect(openedAfterUnlock, isTrue);
  });
}
