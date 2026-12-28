import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

import 'bill_capture_screen.dart';

/// On-device Tesseract adapter. The selected trained-data files are bundled
/// with the app, so recognition does not require a network connection.
class TesseractBillOcrEngine implements BillOcrEngine {
  @override
  Future<String> recognize({
    required String imagePath,
    required BillOcrLanguage language,
  }) {
    return TesseractOcr.extractText(
      imagePath,
      config: OCRConfig(
        language: language.tesseractCode,
        engine: OCREngine.tesseract,
      ),
    );
  }
}
