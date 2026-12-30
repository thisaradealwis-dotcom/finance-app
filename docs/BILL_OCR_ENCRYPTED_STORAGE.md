# Encrypted bill OCR data flow

This document describes the V1 bill-photo/OCR path added by PR #51.

## Data flow

1. The image picker returns a temporary source path.
2. `Store.keepBill(sourcePath)` reads the source image and stores it through the encrypted bill-attachment path. The picker path is not retained by the app.
3. `Store.readBillBytes(fileName)` decrypts the stored attachment into a `Uint8List` in memory.
4. The OCR interface receives bytes, not a persistent bill-file path.
5. Tesseract currently requires a file path, so the adapter writes the decrypted bytes to an app-private temporary-cache file, awaits OCR, and attempts deletion in a `finally` block.
6. Review previews use `Image.memory`; saved bill details use `Store.readBillBytes` and `Image.memory`. The UI does not expose the encrypted attachment path as a plaintext image path.
7. If the user leaves capture without successfully saving the expense, the encrypted attachment is deleted. It is retained only after the save callback confirms success.

## Security boundaries

- The durable bill attachment remains encrypted at rest using the existing Store attachment encryption.
- OCR is local; no OCR content or image is sent to a network service.
- Plaintext OCR input exists briefly in process memory and, because of the current Tesseract plugin API, in an app-private temporary file.
- Temporary-file deletion is best effort. A process crash or OS failure may leave a cache file until the operating system clears it. File deletion is not a guarantee of forensic secure erasure on flash storage.
- The OCR temporary file is not placed in shared/external storage and is not used as the durable bill attachment.
- Never reintroduce `Image.file(store.billFile(...))` or pass an encrypted attachment path directly to Tesseract. The encrypted Store API exposes bytes for this purpose.

## Validation still required

- Exact-head CI: analysis, unit/widget tests, APK build, manifest audit and emulator smoke.
- Android 11 device test: camera and gallery capture, OCR retry, Sinhala/English selection, manual correction, save, reopen details, and cancellation cleanup.
- Verify the durable attachment remains unreadable without the database key and that no plaintext copy remains after a normal OCR completion.
- Family Workspaces remain disabled; this flow is local to the current workspace and does not imply multi-device sharing.
