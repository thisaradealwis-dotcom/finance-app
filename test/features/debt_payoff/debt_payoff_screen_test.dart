import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/features/debt_payoff/debt_payoff.dart';
import 'package:finance_app/features/debt_payoff/debt_payoff_screen.dart';

Future<void> _tapCalculate(WidgetTester tester) async {
  tester.testTextInput.hide();
  await tester.pumpAndSettle();
  final button = find.text('Calculate both plans');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows missing rate, minimum payment and due day', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DebtPayoffScreen(
        debts: const [
          PayoffDebt(
            id: 'card-1',
            name: 'Test card',
            kind: DebtKind.creditCard,
            balanceCents: 100000,
          ),
        ],
        onConfirmDebts: (_) {},
        firstMonth: '2027-01',
      ),
    ));

    await tester.enterText(find.byType(TextField).first, '200.00');
    await _tapCalculate(tester);

    expect(
      find.textContaining('Missing rates: Test card'),
      findsOneWidget,
    );
    expect(find.textContaining('missing payments: Test card'), findsOneWidget);
    expect(find.textContaining('missing due days: Test card'), findsOneWidget);
    expect(find.text('Highest interest first'), findsNothing);
  });

  testWidgets('renders both strategies and returns confirmed debt inputs',
      (tester) async {
    List<PayoffDebt>? confirmed;

    await tester.pumpWidget(MaterialApp(
      home: DebtPayoffScreen(
        debts: const [
          PayoffDebt(
            id: 'card-1',
            name: 'Test card',
            kind: DebtKind.creditCard,
            balanceCents: 100000,
            annualRateBps: 2400,
            minimumPaymentCents: 10000,
            dueDay: 10,
          ),
        ],
        onConfirmDebts: (value) => confirmed = value,
        firstMonth: '2027-01',
      ),
    ));

    await tester.enterText(find.byType(TextField).first, '200.00');
    await tester.tap(find.text('Calculate both plans'));
    await tester.pumpAndSettle();

    expect(find.text('Highest interest first'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Smallest balance first'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Smallest balance first'), findsOneWidget);
    expect(confirmed, isNotNull);
    expect(confirmed, hasLength(1));
    expect(confirmed!.single.annualRateBps, 2400);
    expect(confirmed!.single.minimumPaymentCents, 10000);
    expect(confirmed!.single.dueDay, 10);
  });

  testWidgets('clears an old plan when a later calculation has invalid input',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DebtPayoffScreen(
        debts: const [
          PayoffDebt(
            id: 'card-1',
            name: 'Test card',
            kind: DebtKind.creditCard,
            balanceCents: 100000,
            annualRateBps: 2400,
            minimumPaymentCents: 10000,
            dueDay: 10,
          ),
        ],
        onConfirmDebts: (_) {},
        firstMonth: '2027-01',
      ),
    ));

    final budgetField = find.byType(TextField).first;
    await tester.enterText(budgetField, '200.00');
    await tester.tap(find.text('Calculate both plans'));
    await tester.pumpAndSettle();
    expect(find.text('Highest interest first'), findsOneWidget);

    await tester.enterText(budgetField, 'not money');
    await tester.tap(find.text('Calculate both plans'));
    await tester.pumpAndSettle();

    expect(find.text('Highest interest first'), findsNothing);
    expect(find.text('Enter a valid total monthly debt repayment budget.'),
        findsOneWidget);
  });

  testWidgets('shows per-debt allocation when the budget is below minimums',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DebtPayoffScreen(
        debts: const [
          PayoffDebt(
            id: 'card-1',
            name: 'Test card',
            kind: DebtKind.creditCard,
            balanceCents: 100000,
            annualRateBps: 2400,
            minimumPaymentCents: 10000,
            dueDay: 10,
          ),
        ],
        onConfirmDebts: (_) {},
        firstMonth: '2027-01',
      ),
    ));

    await tester.enterText(find.byType(TextField).first, '50.00');
    await tester.tap(find.text('Calculate both plans'));
    await tester.pumpAndSettle();

    expect(find.text('Highest interest first is not feasible'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Smallest balance first is not feasible'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Smallest balance first is not feasible'), findsOneWidget);
    expect(find.textContaining('Monthly shortfall: LKR 50.00'), findsNWidgets(2));
    expect(
      find.textContaining(
        'Test card: required LKR 100.00, allocated LKR 50.00, unpaid LKR 50.00',
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('does not display aggregate payoff totals for non-amortising debt', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DebtPayoffScreen(
        debts: const [
          PayoffDebt(
            id: 'card-1',
            name: 'Non-amortising card',
            kind: DebtKind.creditCard,
            balanceCents: 50000000,
            annualRateBps: 2800,
            minimumPaymentCents: 100000,
            dueDay: 10,
          ),
        ],
        onConfirmDebts: (_) {},
        firstMonth: '2027-01',
      ),
    ));

    await tester.enterText(find.byType(TextField).first, '1000.00');
    await tester.tap(find.text('Calculate both plans'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Highest interest first has no feasible debt-free result'), findsOneWidget);
    expect(find.textContaining('Aggregate interest and total-payment figures are withheld.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Smallest balance first has no feasible debt-free result'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Smallest balance first has no feasible debt-free result'), findsOneWidget);
    expect(find.textContaining('Aggregate interest and total-payment figures are withheld.'), findsNWidgets(2));
    expect(find.textContaining('Estimated interest:'), findsNothing);
    expect(find.textContaining('Total paid:'), findsNothing);
  });
  testWidgets('clearly discloses that the entered card minimum is fixed in the projection', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DebtPayoffScreen(
        debts: const [
          PayoffDebt(
            id: 'card-fixed',
            name: 'Fixed assumption card',
            kind: DebtKind.creditCard,
            balanceCents: 100000,
            annualRateBps: 2400,
            minimumPaymentCents: 10000,
            dueDay: 10,
          ),
        ],
        onConfirmDebts: (_) {},
        firstMonth: '2027-01',
      ),
    ));

    expect(
      find.textContaining('Assumed fixed at this amount every month.'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.textContaining('held fixed for every projected month'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('held fixed for every projected month'), findsOneWidget);
  });

}
