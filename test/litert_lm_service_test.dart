import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:finance_app/ai/financial_intelligence.dart';
import 'package:finance_app/ai/litert_lm_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('finance/litertLm');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('LiteRT-LM status and model selection use the native local bridge', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'status') return {'status': 'model_not_installed'};
      if (call.method == 'selectModel') return true;
      return null;
    });

    final service = LiteRtLmService();
    expect(await service.status(), 'model_not_installed');
    expect(await service.selectModel(), isTrue);
  });

  test('LiteRT-LM prompt excludes user-entered category and merchant text', () async {
    String? prompt;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'explain') {
        prompt = (call.arguments as Map<Object?, Object?>)['prompt'] as String;
        return {'status': 'success', 'text': 'Recorded spending is above income.'};
      }
      return {'status': 'ready'};
    });

    const insight = FinancialInsight(
      id: 'negative-cash-flow',
      title: 'PRIVATE_CATEGORY_123',
      message: 'PRIVATE_MERCHANT_456',
      severity: 'warning',
      confidence: 1,
      evidence: {'net_cents': -120000, 'private_amount': 999999},
    );

    final answer = await LiteRtLmService().explain([insight]);
    expect(answer, 'Recorded spending is above income.');
    expect(prompt, contains('negative-cash-flow'));
    expect(prompt, contains('-120000'));
    expect(prompt, isNot(contains('PRIVATE_CATEGORY_123')));
    expect(prompt, isNot(contains('PRIVATE_MERCHANT_456')));
    expect(prompt, isNot(contains('999999')));
  });

  test('unknown insight identifiers are rejected before native invocation', () async {
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      called = true;
      return {'status': 'success', 'text': 'unexpected'};
    });

    const insight = FinancialInsight(
      id: 'user-defined-private-insight',
      title: 'Private',
      message: 'Private',
      severity: 'high',
      confidence: 1,
      evidence: {'private_amount': 999999},
    );

    expect(await LiteRtLmService().explain([insight]), isNull);
    expect(called, isFalse);
  });
  test('new spending insights send only allowlisted numeric evidence', () async {
    String? prompt;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'explain') {
        prompt = (call.arguments as Map<Object?, Object?>)['prompt'] as String;
        return {'status': 'success', 'text': 'Review the unusual amount.'};
      }
      return {'status': 'ready'};
    });
    const insight = FinancialInsight(
      id: 'unusual-expense-amounts',
      title: 'PRIVATE_MERCHANT_NAME',
      message: 'PRIVATE_NOTE_TEXT',
      severity: 'warning',
      confidence: 0.8,
      evidence: {
        'unusual_count': 1,
        'categories_above_average': 2,
        'private_label': 999999,
      },
    );
    expect(await LiteRtLmService().explain([insight]), 'Review the unusual amount.');
    expect(prompt, contains('unusual-expense-amounts'));
    expect(prompt, contains('categories_above_average'));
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
      return {'status': 'ready'};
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
    expect(await LiteRtLmService().explain([insight]), 'Review the standing transfer.');
    expect(prompt, contains('recurring-transfer-candidates'));
    expect(prompt, contains('45000'));
    expect(prompt, isNot(contains('PRIVATE_ACCOUNT_LABEL')));
    expect(prompt, isNot(contains('PRIVATE_TRANSFER_DESCRIPTION')));
    expect(prompt, isNot(contains('999999')));
  });

}
