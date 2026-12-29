import 'package:finance_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shows fixed safe StateError diagnostics for startup failures', () {
    expect(
      safeStartupErrorMessage(
        StateError('The encrypted database failed integrity validation.'),
      ),
      'The encrypted database failed integrity validation.',
    );
  });

  test('does not expose arbitrary exception details in startup UI', () {
    expect(
      safeStartupErrorMessage(
        StateError('/private/path/finance.db: synthetic platform failure'),
      ),
      contains('The app could not open its encrypted records.'),
    );
    expect(
      safeStartupErrorMessage(
        StateError('/private/path/finance.db: synthetic platform failure'),
      ),
      isNot(contains('/private/path/finance.db')),
    );
  });
}
