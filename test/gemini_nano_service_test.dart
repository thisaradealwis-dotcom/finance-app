import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/ai/financial_intelligence.dart';
import 'package:finance_app/ai/gemini_nano_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('finance/geminiNano');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('Gemini context excludes user-entered category and message text', () async {
    String? capturedPrompt;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'explain') {
        capturedPrompt = (call.arguments as Map<Object?, Object?>)['prompt'] as String;
        return {'status': 'success', 'text': 'These are recorded figures.'};
      }
      return {'status': 'unavailable'};
    });

    const insight = FinancialInsight(
      id: 'largest-expense-category',
      title: 'Sensitive custom category: PRIVATE_CATEGORY_123',
      message: 'PRIVATE_MERCHANT_456 should not be sent to the model.',
      severity: 'info',
      confidence: 1,
      evidence: {'category_expense_cents': 120000},
    );

    final answer = await GeminiNanoService().explain([insight]);

    expect(answer, 'These are recorded figures.');
    expect(capturedPrompt, contains('largest-expense-category'));
    expect(capturedPrompt, contains('120000'));
    expect(capturedPrompt, isNot(contains('PRIVATE_CATEGORY_123')));
    expect(capturedPrompt, isNot(contains('PRIVATE_MERCHANT_456')));
  });

  test('unknown insight identifiers are not sent to Gemini', () async {
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      called = true;
      return {'status': 'success', 'text': 'unexpected'};
    });

    const insight = FinancialInsight(
      id: 'untrusted-user-created-insight',
      title: 'Private',
      message: 'Private',
      severity: 'high',
      confidence: 1,
      evidence: {'private_amount': 999999},
    );

    final answer = await GeminiNanoService().explain([insight]);

    expect(answer, isNull);
    expect(called, isFalse);
  });
  test('new recurring insights send only allowlisted numeric evidence', () async {
    String? prompt;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'explain') {
        prompt = (call.arguments as Map<Object?, Object?>)['prompt'] as String;
        return {'status': 'success', 'text': 'Review the recurring candidate.'};
      }
      return {'status': 'unavailable'};
    });
    const insight = FinancialInsight(
      id: 'recurring-payment-candidates',
      title: 'PRIVATE_MERCHANT_NAME',
      message: 'PRIVATE_NOTE_TEXT',
      severity: 'info',
      confidence: 0.8,
      evidence: {
        'candidate_count': 2,
        'expected_next_30_days_cents': 45000,
        'private_label': 999999,
      },
    );
    expect(await GeminiNanoService().explain([insight]), 'Review the recurring candidate.');
    expect(prompt, contains('recurring-payment-candidates'));
    expect(prompt, contains('45000'));
    expect(prompt, isNot(contains('PRIVATE_MERCHANT_NAME')));
    expect(prompt, isNot(contains('PRIVATE_NOTE_TEXT')));
    expect(prompt, isNot(contains('999999')));
  });

  test('recurring transfer insights expose only numeric aggregates', () async {
    String? prompt;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'explain') {
        prompt = (call.arguments as Map<Object?, Object?>)['prompt'] as String;
        return {'status': 'success', 'text': 'Review the standing transfer.'};
      }
      return {'status': 'unavailable'};
    });
    const insight = FinancialInsight(
      id: 'recurring-transfer-candidates',
      title: 'PRIVATE_ACCOUNT_LABEL',
      message: 'PRIVATE_TRANSFER_DESCRIPTION',
      severity: 'info',
      confidence: 0.8,
      evidence: {
        'transfer_candidate_count': 1,
        'expected_transfer_30_days_cents': 45000,
        'private_label': 999999,
      },
    );
    expect(await GeminiNanoService().explain([insight]), 'Review the standing transfer.');
    expect(prompt, contains('recurring-transfer-candidates'));
    expect(prompt, contains('45000'));
    expect(prompt, isNot(contains('PRIVATE_ACCOUNT_LABEL')));
    expect(prompt, isNot(contains('PRIVATE_TRANSFER_DESCRIPTION')));
    expect(prompt, isNot(contains('999999')));
  });

}
