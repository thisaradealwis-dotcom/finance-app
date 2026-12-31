import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/ai/advisor_intent_parser.dart';

void main() {
  const parser = AdvisorIntentParser();

  test('accepts only allowlisted intent values from JSON', () {
    expect(parser.parse('{"intent":"spending_trend"}'), 'spending_trend');
    expect(parser.parse('prefix {"intent":"debt"} suffix'), 'debt');
    expect(parser.parse('{"intent":"delete_all"}'), isNull);
    expect(parser.parse('not json'), isNull);
  });

  test('prompt is bounded and asks the model to classify only', () {
    final prompt = parser.promptFor('How much did I spend last month?');
    expect(prompt, contains('Do not answer'));
    expect(prompt, contains('last_month'));
    expect(prompt, contains('How much did I spend last month?'));
    expect(parser.promptFor('x' * 600), endsWith('x' * 500 + '\n'));
  });

  test('maps model intent to deterministic Advisor query phrases', () {
    expect(parser.routeQuestion('upcoming_bills', 'original'), 'upcoming bills');
    expect(parser.routeQuestion('expenses', 'original'), 'expenses');
    expect(parser.routeQuestion('category_spending', 'How much on food?'),
        'How much on food?');
    expect(parser.routeQuestion('unknown', 'original'), 'original');
  });
}
