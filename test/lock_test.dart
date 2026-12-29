import 'package:finance_app/lock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('finance/lock');
  var unlockAllowed = false;
  var deviceSecure = true;
  var appLockEnabled = true;
  var openedAfterUnlock = false;
  var closedAfterRelock = false;
  var unlockCount = 0;
  var currentTime = DateTime(2026, 1, 1);

  setUp(() {
    unlockAllowed = false;
    deviceSecure = true;
    appLockEnabled = true;
    openedAfterUnlock = false;
    closedAfterRelock = false;
    unlockCount = 0;
    currentTime = DateTime(2026, 1, 1);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'state':
          return <String, bool>{'secure': deviceSecure, 'on': appLockEnabled};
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
          onUnlocked: () async { openedAfterUnlock = true; },
          onLocked: () async { closedAfterRelock = true; },
          clock: () => currentTime,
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

  testWidgets('database remains gated when app lock is off but device lock is absent',
      (tester) async {
    appLockEnabled = false;
    deviceSecure = false;

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => LockGate(
          child: child!,
          onUnlocked: () async { openedAfterUnlock = true; },
          clock: () => currentTime,
        ),
        home: const Scaffold(body: Text('Sensitive finance records')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('My Finance is locked'), findsOneWidget);
    expect(find.textContaining('Set a PIN, pattern, or password'), findsOneWidget);
    expect(find.text('Sensitive finance records'), findsNothing);
    expect(openedAfterUnlock, isFalse);
  });

  testWidgets('removing the device credential relocks the app on resume',
      (tester) async {
    unlockAllowed = true;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => LockGate(
          child: child!,
          onUnlocked: () async { openedAfterUnlock = true; unlockCount++; },
          onLocked: () async { closedAfterRelock = true; },
          clock: () => currentTime,
        ),
        home: const Scaffold(body: Text('Sensitive finance records')),
      ),
    );
    await tester.pumpAndSettle();
    expect(openedAfterUnlock, isTrue);
    expect(unlockCount, 1);
    expect(find.text('Sensitive finance records'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    currentTime = currentTime.add(const Duration(seconds: 61));
    deviceSecure = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('My Finance is locked'), findsOneWidget);
    expect(find.text('Sensitive finance records'), findsNothing);
    expect(closedAfterRelock, isTrue);

    // Restoring a secure credential must allow the next successful unlock to
    // reopen the database rather than suppressing the callback after relock.
    deviceSecure = true;
    unlockAllowed = true;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Sensitive finance records'), findsOneWidget);
    expect(unlockCount, 2);
  });

  testWidgets('app lock fails closed when the phone credential has been removed',
      (tester) async {
    deviceSecure = false;

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => LockGate(
          child: child!,
          onUnlocked: () async { openedAfterUnlock = true; },
        ),
        home: const Scaffold(body: Text('Sensitive finance records')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('My Finance is locked'), findsOneWidget);
    expect(find.textContaining('Set a PIN, pattern, or password'), findsOneWidget);
    expect(find.text('Sensitive finance records'), findsNothing);
    expect(openedAfterUnlock, isFalse);

    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();

    expect(find.text('My Finance is locked'), findsOneWidget);
    expect(find.text('Sensitive finance records'), findsNothing);
    expect(openedAfterUnlock, isFalse);
  });
}
