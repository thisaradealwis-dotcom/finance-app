import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

import 'bill_capture_screen.dart';

/// On-device Tesseract adapter. Plaintext image bytes are written only to an
/// app-private temporary file for the duration of OCR, then deleted.
class TesseractBillOcrEngine implements BillOcrEngine {
  @override
  Future<String> recognize({
    required Uint8List imageBytes,
    required BillOcrLanguage language,
  }) async {
    if (imageBytes.isEmpty || imageBytes.length > 25 * 1024 * 1024) {
      throw ArgumentError('Bill photo is empty or exceeds the OCR size limit.');
    }
    final directory = await getTemporaryDirectory();
    final file = File(
      '${directory.path}${Platform.pathSeparator}finance_bill_ocr_${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await file.writeAsBytes(imageBytes, flush: true);
      return await TesseractOcr.extractText(
        file.path,
        config: OCRConfig(
          language: language.tesseractCode,
          engine: OCREngine.tesseract,
        ),
      );
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Best-effort cleanup; the file is app-private cache, never shared.
      }
    }
  }
}
