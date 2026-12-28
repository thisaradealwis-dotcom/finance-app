import 'dart:io';

import 'package:finance_app/features/bill_intelligence/bill_capture_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class FakeBillOcrEngine implements BillOcrEngine {
  String? imagePath;
  BillOcrLanguage? language;

  @override
  Future<String> recognize({
    required String imagePath,
    required BillOcrLanguage language,
  }) async {
    this.imagePath = imagePath;
    this.language = language;
    return 'Rice 123.45\nGrand Total 123.45';
  }
}

void main() {
  late Directory temporaryDirectory;
  late File sourcePhoto;
  late File savedPhoto;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('bill-scan-test-');
    sourcePhoto = File('${temporaryDirectory.path}/receipt.jpg');
    savedPhoto = File('${temporaryDirectory.path}/private-receipt.jpg');
    await sourcePhoto.writeAsBytes([1, 2, 3, 4]);
    await savedPhoto.writeAsBytes([1, 2, 3, 4]);
  });

  tearDown(() async {
    await temporaryDirectory.delete(recursive: true);
  });

  testWidgets('copies selected photo privately and sends saved path to OCR', (tester) async {
    final engine = FakeBillOcrEngine();
    final pickedSources = <ImageSource>[];
    final savedSources = <String>[];
    BillIntelligenceResult? result;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (sourcePath) async {
          savedSources.add(sourcePath);
          return 'private-receipt.jpg';
        },
        billPathForName: (_) => savedPhoto.path,
        ocrEngine: engine,
        pickImage: (source) async {
          pickedSources.add(source);
          return XFile(sourcePhoto.path);
        },
        onConfirm: (value) => result = value,
      ),
    ));

    await tester.tap(find.text('Choose photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    expect(pickedSources, [ImageSource.gallery]);
    expect(savedSources, [sourcePhoto.path]);
    expect(engine.imagePath, savedPhoto.path);
    expect(engine.language, BillOcrLanguage.englishAndSinhala);
    expect(await File(engine.imagePath!).exists(), isTrue);
    expect(find.text('Bill photo saved privately'), findsOneWidget);

    await tester.tap(find.text('Review extracted items'));
    await tester.pumpAndSettle();
    expect(find.text('Review bill items'), findsOneWidget);
    expect(find.text('Original bill photo — pinch to zoom'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile).first,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Confirm verified items'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Confirm verified items'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.draft.canConfirm, isTrue);
    expect(result!.billFileName, 'private-receipt.jpg');
  });

  testWidgets('uses selected Sinhala OCR language', (tester) async {
    final engine = FakeBillOcrEngine();
    ImageSource? selectedSource;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (_) async => 'private-receipt.jpg',
        billPathForName: (_) => savedPhoto.path,
        ocrEngine: engine,
        pickImage: (source) async {
          selectedSource = source;
          return XFile(sourcePhoto.path);
        },
        onConfirm: (_) {},
      ),
    ));

    await tester.tap(find.byType(DropdownButtonFormField<BillOcrLanguage>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sinhala').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    expect(selectedSource, ImageSource.camera);
    expect(engine.language, BillOcrLanguage.sinhala);
  });
}
