import 'package:finance_app/records/models/entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseCents', () {
    test('accepts plain and correctly grouped LKR amounts', () {
      expect(parseCents('1250'), 125000);
      expect(parseCents('1,250.50'), 125050);
      expect(parseCents('999,999,999.99'), 99999999999);
      expect(parseCents('0.50'), 50);
    });

    test('rejects malformed grouping and unsupported precision', () {
      for (final value in [
        '12,34', '1,,200', ',100', '100,', '1.234',
        '-100', 'Rs. 100', '1,23,456', '',
      ]) {
        expect(parseCents(value), isNull, reason: value);
      }
    });
  });
}
