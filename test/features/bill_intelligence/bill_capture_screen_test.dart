import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:finance_app/features/bill_intelligence/bill_capture_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class FakeBillOcrEngine implements BillOcrEngine {
  Uint8List? imageBytes;
  BillOcrLanguage? language;

  @override
  Future<String> recognize({
    required Uint8List imageBytes,
    required BillOcrLanguage language,
  }) async {
    this.imageBytes = imageBytes;
    this.language = language;
    return 'Rice 123.45\nGrand Total 123.45';
  }
}

void main() {
  late Directory temporaryDirectory;
  late File sourcePhoto;
  late Uint8List pixel;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('bill-scan-test-');
    sourcePhoto = File('${temporaryDirectory.path}/receipt.png');
    // Use a valid tiny PNG so the review widget can decode the in-memory bytes.
    pixel = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
    );
    await sourcePhoto.writeAsBytes(pixel);
  });

  tearDown(() async {
    await temporaryDirectory.delete(recursive: true);
  });

  testWidgets('stores photo through encrypted callback and sends decrypted bytes to OCR', (tester) async {
    final engine = FakeBillOcrEngine();
    final pickedSources = <ImageSource>[];
    final savedSources = <String>[];
    final deletedPhotos = <String>[];

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (sourcePath) async {
          savedSources.add(sourcePath);
          return 'private-receipt.jpg';
        },
        readPhotoBytes: (_) async => pixel,
        deletePhoto: (fileName) async { deletedPhotos.add(fileName); },
        photoPreviewBuilder: (_) => const SizedBox(width: 100, height: 100),
        ocrEngine: engine,
        pickImage: (source) async {
          pickedSources.add(source);
          return XFile(sourcePhoto.path);
        },
        onConfirm: (_) async => false,
      ),
    ));

    await tester.tap(find.text('Choose photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(pickedSources, [ImageSource.gallery]);
    expect(savedSources, [sourcePhoto.path]);
    expect(engine.imageBytes, pixel);
    expect(engine.language, BillOcrLanguage.englishAndSinhala);
    expect(find.text('Encrypted bill photo saved'), findsOneWidget);
    expect(find.text('Review extracted items'), findsOneWidget);

    await tester.tap(find.text('Review extracted items'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Review bill items'), findsOneWidget);
    expect(find.text('Original bill photo — pinch to zoom'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(deletedPhotos, ['private-receipt.jpg']);
  });

  testWidgets('uses selected Sinhala OCR language', (tester) async {
    final engine = FakeBillOcrEngine();
    ImageSource? selectedSource;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        keepPhoto: (_) async => 'private-receipt.jpg',
        readPhotoBytes: (_) async => pixel,
        deletePhoto: (_) async {},
        ocrEngine: engine,
        pickImage: (source) async {
          selectedSource = source;
          return XFile(sourcePhoto.path);
        },
        onConfirm: (_) async => false,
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
