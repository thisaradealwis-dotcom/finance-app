import 'package:finance_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('application composition root is available', () {
    expect(const FinanceBootstrap(), isA<FinanceBootstrap>());
  });
}
