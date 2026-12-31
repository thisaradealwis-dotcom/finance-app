import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('finance/advisor_ai');

  testWidgets('on-device AI bridge reports safe runtime availability', (tester) async {
    final gemini = await channel.invokeMapMethod<String, dynamic>('geminiStatus');
    expect(gemini, isNotNull);
    expect(
      ['available', 'downloadable', 'downloading', 'unavailable', 'unsupported'],
      contains(gemini!['status']),
    );
    expect(gemini['available'], isA<bool>());
    if (gemini['available'] == true) {
      final output = await channel.invokeMethod<String>(
        'geminiGenerate',
        {'prompt': 'Return exactly {"intent":"unknown","category":""}.'},
      );
      expect(output, isNotEmpty);
    }

    final liteRt = await channel.invokeMapMethod<String, dynamic>('liteRtStatus');
    expect(liteRt, isNotNull);
    expect(['model_ready', 'model_missing'], contains(liteRt!['status']));
    expect(liteRt['available'], isA<bool>());
    expect(liteRt['modelBytes'], isA<num>());
    if (liteRt['available'] != true) {
      await expectLater(
        channel.invokeMethod<String>(
          'liteRtGenerate',
          {'prompt': 'Return {"intent":"unknown","category":""}.'},
        ),
        throwsA(isA<PlatformException>()),
      );
    }
  });
}
