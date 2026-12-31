import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finance_app/ai/advisor_ai_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('finance/advisor_ai');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('sends only the current question to the selected local model channel', () async {
    MethodCall? observed;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      observed = call;
      return '{"intent":"debt","category":""}';
    });

    const question = 'How much do I owe on my loans?';
    final output = await const AdvisorAiService().classifyQuestion(
      AdvisorModelProvider.geminiNano,
      question,
    );

    expect(output, contains('"intent":"debt"'));
    expect(observed?.method, 'geminiGenerate');
    final arguments = observed?.arguments as Map<Object?, Object?>;
    final prompt = arguments['prompt'] as String;
    expect(prompt, contains(question));
    expect(prompt, isNot(contains('LKR 999999')));
    expect(prompt, contains('Do not calculate'));
  });

  test('rejects empty and oversized questions before platform invocation', () async {
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      called = true;
      return '';
    });

    await expectLater(
      const AdvisorAiService().classifyQuestion(AdvisorModelProvider.liteRtLm, '  '),
      throwsArgumentError,
    );
    await expectLater(
      const AdvisorAiService().classifyQuestion(AdvisorModelProvider.liteRtLm, List<String>.filled(1001, 'x').join()),
      throwsArgumentError,
    );
    expect(called, isFalse);
  });
  test('maps supported model intents to deterministic local questions', () {
    expect(
      AdvisorAiService.canonicalQuestion(
        '{"intent":"spending_trends","category":""}',
        const ['Food'],
      ),
      'spending trend',
    );
    expect(
      AdvisorAiService.canonicalQuestion(
        '{"intent":"previous_month","category":""}',
        const ['Food'],
      ),
      'last month',
    );
  });

  test('accepts a category only when it exactly matches a local category', () {
    expect(
      AdvisorAiService.canonicalQuestion(
        '{"intent":"category_expenses","category":"food"}',
        const ['Food', 'Travel'],
      ),
      'spending in Food',
    );
    expect(
      AdvisorAiService.canonicalQuestion(
        '{"intent":"category_expenses","category":"Food and rent"}',
        const ['Food', 'Rent'],
      ),
      isNull,
    );
  });

  test('rejects unknown, malformed and non-object model output', () {
    expect(
      AdvisorAiService.canonicalQuestion(
        '{"intent":"send_money","category":""}',
        const ['Food'],
      ),
      isNull,
    );
    expect(
      AdvisorAiService.canonicalQuestion('not json', const ['Food']),
      isNull,
    );
    expect(
      AdvisorAiService.canonicalQuestion(
        'Answer: {"intent":"unknown","category":""}',
        const ['Food'],
      ),
      isNull,
    );
  });

  test('does not trust a model-proposed category that is not in the ledger', () {
    expect(
      AdvisorAiService.canonicalQuestion(
        '{"intent":"category_expenses","category":"Banking"}',
        const ['Food', 'Travel'],
      ),
      isNull,
    );
  });

  test('grounds Sinhala category names against local ledger labels', () {
    expect(
      AdvisorAiService.canonicalQuestion(
        '{"intent":"category_expenses","category":"ආහාර"}',
        const ['ආහාර', 'ගමන්'],
      ),
      'spending in ආහාර',
    );
  });

}
