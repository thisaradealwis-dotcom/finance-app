# Offline bill OCR language models

The Android app bundles the official Tesseract 4.1.0 `tessdata_fast` LSTM models for English (`eng`) and Sinhala (`sin`).

Run `bash tool/prepare_ocr_assets.sh` before `flutter pub get` and building locally. GitHub Actions does this automatically.

The model files are downloaded from the official Tesseract project at a pinned release tag and are not checked into this repository. The `tessdata_fast` models are distributed under Apache License 2.0; see the [upstream license](https://github.com/tesseract-ocr/tessdata_fast/blob/4.1.0/LICENSE). The generated APK includes them as Flutter assets, so OCR runs offline after installation. No OCR request is sent to a server.

These are fast models selected to limit APK size and CPU time. They are not validated against a representative set of Sri Lankan thermal receipts yet. Sinhala recognition quality must be measured on real, user-approved sample images before describing Sinhala OCR as production-accurate. All OCR output remains untrusted and requires manual verification.
