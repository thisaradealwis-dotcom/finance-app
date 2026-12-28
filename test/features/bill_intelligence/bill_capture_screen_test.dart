import 'dart:io';

import 'package:finance_app/features/bill_intelligence/bill_capture_screen.dart';
import 'package:finance_app/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
  late Directory billDirectory;
  late File sourcePhoto;
  late Database database;
  late Store store;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp('bill-scan-test-');
    billDirectory = Directory('${temporaryDirectory.path}/private-bills');
    await billDirectory.create();
    sourcePhoto = File('${temporaryDirectory.path}/receipt.jpg');
    await sourcePhoto.writeAsBytes([1, 2, 3, 4]);
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    store = Store.testing(database, billDirectory);
  });

  tearDown(() async {
    await store.close();
    await temporaryDirectory.delete(recursive: true);
  });

  testWidgets('copies selected photo privately and sends saved path to OCR', (tester) async {
    final engine = FakeBillOcrEngine();
    final pickedSources = <ImageSource>[];
    BillIntelligenceResult? result;

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        store: store,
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
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(pickedSources, [ImageSource.gallery]);
    expect(engine.imagePath, isNot(sourcePhoto.path));
    expect(engine.language, BillOcrLanguage.english);
    expect(await File(engine.imagePath!).exists(), isTrue);
    expect(await billDirectory.list().length, 1);
    expect(find.text('Bill photo saved privately'), findsOneWidget);

    await tester.tap(find.text('Review extracted items'));
    await tester.pumpAndSettle();
    expect(find.text('Review bill items'), findsOneWidget);

    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();
    await tester.tap(find.text('Confirm verified items'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.draft.canConfirm, isTrue);
    expect(result!.billFileName, isNotEmpty);
    expect(await store.billFile(result!.billFileName).exists(), isTrue);
  });

  testWidgets('uses selected Sinhala OCR language', (tester) async {
    final engine = FakeBillOcrEngine();

    await tester.pumpWidget(MaterialApp(
      home: BillCaptureScreen(
        store: store,
        ocrEngine: engine,
        pickImage: (_) async => XFile(sourcePhoto.path),
        onConfirm: (_) {},
      ),
    ));

    await tester.tap(find.byType(DropdownButtonFormField<BillOcrLanguage>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sinhala').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose photo'));
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(engine.language, BillOcrLanguage.sinhala);
  });
}
