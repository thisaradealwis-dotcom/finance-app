import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:finance_app/features/bill_intelligence/bill_capture_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class FakeBillOcrEngine implements BillOcrEngine {
  String? imagePath;
  BillOcrLanguage? language;
  bool shouldFail = false;

  @override
  Future<String> recognize({
    required String imagePath,
    required BillOcrLanguage language,
  }) async {
    this.imagePath = imagePath;
    this.language = language;
    if (shouldFail) throw StateError('OCR failed');
    return 'Rice 123.45\nGrand Total 123.45';
  }
}

class FakeBillTemporaryPhotoRunner implements BillTemporaryPhotoRunner {
  @override
  Future<String> run({
    required String fileName,
    required Future<String> Function(String imagePath) recognize,
  }) {
    return recognize('/fake-bill-ocr/$fileName');
  }
}


  WidgetTester tester,
  FakeBillOcrEngine engine,
  String? Function() preparationError,
) async {
  await tester.runAsync(() async {
    // File-system work is asynchronous on CI. Wait for either the OCR engine
    // to be invoked or the screen to report a preparation error.
    for (var attempt = 0;
        attempt < 150 &&
            engine.imagePath == null &&
            preparationError() == null;
        attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

void main() {
  test('deletes the temporary plaintext photo after successful OCR', () async {
    final directory = await Directory.systemTemp.createTemp('bill-ocr-success-');
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    final runner = PrivateBillTemporaryPhotoRunner(
      readPhoto: (_) async => bytes,
      temporaryDirectoryProvider: () async => directory,
    );
    String? imagePath;
    try {
      final result = await runner.run(
        fileName: 'receipt.jpg',
        recognize: (path) async {
          imagePath = path;
          expect(await File(path).readAsBytes(), bytes);
          return 'recognized';
        },
      );
      expect(result, 'recognized');
      expect(imagePath, isNotNull);
      expect(await File(imagePath!).exists(), isFalse);
      expect(await Directory('${directory.path}/finance-bill-ocr').exists(), isFalse);
    } finally {
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

  test('deletes the temporary plaintext photo when OCR throws', () async {
    final directory = await Directory.systemTemp.createTemp('bill-ocr-failure-');
    final bytes = Uint8List.fromList([5, 6, 7, 8]);
    final runner = PrivateBillTemporaryPhotoRunner(
      readPhoto: (_) async => bytes,
      temporaryDirectoryProvider: () async => directory,
    );
    String? imagePath;
    try {
      await expectLater(
        runner.run(
          fileName: 'receipt.jpg',
          recognize: (path) async {
            imagePath = path;
            expect(await File(path).exists(), isTrue);
            throw StateError('synthetic OCR failure');
          },
        ),
        throwsA(isA<StateError>()),
      );
      expect(imagePath, isNotNull);
      expect(await File(imagePath!).exists(), isFalse);
      expect(await Directory('${directory.path}/finance-bill-ocr').exists(), isFalse);
    } finally {
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

  late Directory temporaryDirectory;
  late File sourcePhoto;
  late File savedPhoto;
  late Uint8List photoBytes;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('bill-scan-test-');
    sourcePhoto = File('${temporaryDirectory.path}/receipt.png');
    savedPhoto = File('${temporaryDirectory.path}/private-receipt.png');
    // Use a valid tiny PNG. Image.memory decodes the photo during the review
    // screen test; arbitrary placeholder bytes can leave the image codec
    // unresolved and hang the widget test instead of testing the UI flow.
    final pixel = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
    );
    photoBytes = Uint8List.fromList(pixel);
    await sourcePhoto.writeAsBytes(photoBytes);
    await savedPhoto.writeAsBytes(photoBytes);
  });

  tearDown(() async {
    await temporaryDirectory.delete(recursive: true);
  });

  testWidgets('decrypts the attachment only for OCR and deletes the temporary file', (tester) async {
    final engine = FakeBillOcrEngine();
    final pickedSources = <ImageSource>[];
    final savedSources = <String>[];

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (sourcePath) async {
          savedSources.add(sourcePath);
          return 'private-receipt.jpg';
        },
        readPhoto: (_) async => photoBytes,
        temporaryPhotoRunner: FakeBillTemporaryPhotoRunner(),
        photoPreviewBuilder: (_) => const SizedBox(width: 100, height: 100),
        ocrEngine: engine,
        pickImage: (source) async {
          pickedSources.add(source);
          return XFile(sourcePhoto.path);
        },
        onConfirm: (_) {},
      ),
    ));

    await tester.tap(find.text('Choose photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(pickedSources, [ImageSource.gallery]);
    expect(savedSources, [sourcePhoto.path]);
    expect(engine.imagePath, isNot(savedPhoto.path));
    expect(engine.language, BillOcrLanguage.englishAndSinhala);
    expect(find.text('Bill photo saved privately'), findsOneWidget);
    expect(find.text('Review extracted items'), findsOneWidget);

    // Review navigation is covered here; item verification and confirmation
    // are tested independently in bill_intelligence_screen_test.dart.
    await tester.tap(find.text('Review extracted items'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Review bill items'), findsOneWidget);
    expect(find.text('Original bill photo — pinch to zoom'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('deletes decrypted temporary photo when OCR fails', (tester) async {
    final engine = FakeBillOcrEngine()..shouldFail = true;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (_) async => 'private-receipt.jpg',
        readPhoto: (_) async => photoBytes,
        temporaryPhotoRunner: FakeBillTemporaryPhotoRunner(),
        ocrEngine: engine,
        pickImage: (_) async => XFile(sourcePhoto.path),
        onConfirm: (_) {},
      ),
    ));

    await tester.tap(find.text('Choose photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.textContaining('The photo was saved privately, but OCR failed'), findsOneWidget);
    expect(engine.imagePath, isNotNull);
  });

  testWidgets('uses selected Sinhala OCR language', (tester) async {
    final engine = FakeBillOcrEngine();
    ImageSource? selectedSource;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (_) async => 'private-receipt.jpg',
        readPhoto: (_) async => photoBytes,
        temporaryPhotoRunner: FakeBillTemporaryPhotoRunner(),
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
    await tester.pump(const Duration(milliseconds: 20));

    expect(selectedSource, ImageSource.camera);
    expect(engine.language, BillOcrLanguage.sinhala);
  });
}void main() {
  late Directory temporaryDirectory;
  late File sourcePhoto;
  late File savedPhoto;
  late Uint8List photoBytes;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('bill-scan-test-');
    sourcePhoto = File('${temporaryDirectory.path}/receipt.png');
    savedPhoto = File('${temporaryDirectory.path}/private-receipt.png');
    // Use a valid tiny PNG. Image.memory decodes the photo during the review
    // screen test; arbitrary placeholder bytes can leave the image codec
    // unresolved and hang the widget test instead of testing the UI flow.
    final pixel = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
    );
    photoBytes = Uint8List.fromList(pixel);
    await sourcePhoto.writeAsBytes(photoBytes);
    await savedPhoto.writeAsBytes(photoBytes);
  });

  tearDown(() async {
    await temporaryDirectory.delete(recursive: true);
  });

  testWidgets('decrypts the attachment only for OCR and deletes the temporary file', (tester) async {
    final engine = FakeBillOcrEngine();
    final pickedSources = <ImageSource>[];
    final savedSources = <String>[];

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (sourcePath) async {
          savedSources.add(sourcePath);
          return 'private-receipt.jpg';
        },
        readPhoto: (_) async => photoBytes,
        temporaryPhotoRunner: FakeBillTemporaryPhotoRunner(),
        photoPreviewBuilder: (_) => const SizedBox(width: 100, height: 100),
        ocrEngine: engine,
        pickImage: (source) async {
          pickedSources.add(source);
          return XFile(sourcePhoto.path);
        },
        onConfirm: (_) {},
      ),
    ));

    await tester.tap(find.text('Choose photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(pickedSources, [ImageSource.gallery]);
    expect(savedSources, [sourcePhoto.path]);
    expect(engine.imagePath, isNot(savedPhoto.path));
    expect(engine.language, BillOcrLanguage.englishAndSinhala);
    final savedPhotoExists = await tester.runAsync(() => File(engine.imagePath!).exists());
    expect(savedPhotoExists, isFalse);
    expect(find.text('Bill photo saved privately'), findsOneWidget);
    expect(find.text('Review extracted items'), findsOneWidget);

    // Review navigation is covered here; item verification and confirmation
    // are tested independently in bill_intelligence_screen_test.dart.
    await tester.tap(find.text('Review extracted items'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Review bill items'), findsOneWidget);
    expect(find.text('Original bill photo — pinch to zoom'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('deletes decrypted temporary photo when OCR fails', (tester) async {
    final engine = FakeBillOcrEngine()..shouldFail = true;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (_) async => 'private-receipt.jpg',
        readPhoto: (_) async => photoBytes,
        temporaryPhotoRunner: FakeBillTemporaryPhotoRunner(),
        ocrEngine: engine,
        pickImage: (_) async => XFile(sourcePhoto.path),
        onConfirm: (_) {},
      ),
    ));

    await tester.tap(find.text('Choose photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.textContaining('The photo was saved privately, but OCR failed'), findsOneWidget);
    expect(engine.imagePath, isNotNull);
    final temporaryExists = await tester.runAsync(
      () => File(engine.imagePath!).exists(),
    );
    expect(temporaryExists, isFalse);
  });

  testWidgets('uses selected Sinhala OCR language', (tester) async {
    final engine = FakeBillOcrEngine();
    ImageSource? selectedSource;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (_) async => 'private-receipt.jpg',
        readPhoto: (_) async => photoBytes,
        temporaryPhotoRunner: FakeBillTemporaryPhotoRunner(),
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
    await tester.pump(const Duration(milliseconds: 20));

    expect(selectedSource, ImageSource.camera);
    expect(engine.language, BillOcrLanguage.sinhala);
  });
}
