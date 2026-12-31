import 'package:finance_app/ui/interaction.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('press feedback cancels when the pointer leaves the target', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: PressableSurface(
            onPressed: () => taps++,
            child: const SizedBox(width: 120, height: 56, child: Text('Action')),
          ),
        ),
      ),
    ));

    final target = find.byType(PressableSurface);
    final center = tester.getCenter(target);
    final gesture = await tester.startGesture(center);
    // Start the ticker on its first frame, then advance the spring. A single
    // large pump can start the ticker at the end of the interval in CI.
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 100));
    final pressTransform = tester.widget<Transform>(
      find.descendant(
        of: target,
        matching: find.byKey(const ValueKey('press-feedback-transform')),
      ),
    );
    // The Z axis remains 1.0 for a 2D scale, so inspect the X scale.
    expect(pressTransform.transform.storage[0], lessThan(1));

    await gesture.moveTo(Offset(center.dx + 220, center.dy + 180));
    await tester.pump(const Duration(milliseconds: 32));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(taps, 0);

    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('pressable exposes an accessible button semantic', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PressableSurface(
          semanticLabel: 'Save transaction',
          onPressed: () {},
          child: const SizedBox(width: 120, height: 48),
        ),
      ),
    ));
    expect(find.bySemanticsLabel('Save transaction'), findsOneWidget);
    expect(tester.getSemantics(find.byType(PressableSurface)), matchesSemantics(
      label: 'Save transaction',
      isButton: true,
      hasEnabledState: true,
      isEnabled: true,
      hasTapAction: true,
    ));
    semantics.dispose();
  });
}
