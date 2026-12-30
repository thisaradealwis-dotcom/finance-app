import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:image_picker/image_picker.dart';

import 'bill_intelligence.dart';
import 'bill_intelligence_screen.dart';

enum BillOcrLanguage {
  english('English', 'eng'),
  sinhala('Sinhala', 'sin'),
  englishAndSinhala('English + Sinhala', 'eng+sin');

  const BillOcrLanguage(this.label, this.tesseractCode);
  final String label;
  final String tesseractCode;
}

/// OCR is injected so the capture/review flow can be tested without invoking
/// native code. The production implementation must process the image locally.
abstract interface class BillOcrEngine {
  Future<String> recognize({
    required String imagePath,
    required BillOcrLanguage language,
  });
}

abstract interface class BillTemporaryPhotoRunner {
  Future<String> run({
    required String fileName,
    required Future<String> Function(String imagePath) recognize,
  });
}

class PrivateBillTemporaryPhotoRunner implements BillTemporaryPhotoRunner {
  const PrivateBillTemporaryPhotoRunner({
    required this.readPhoto,
    required this.temporaryDirectoryProvider,
  });

  final Future<Uint8List> Function(String fileName) readPhoto;
  final Future<Directory> Function() temporaryDirectoryProvider;

  @override
  Future<String> run({
    required String fileName,
    required Future<String> Function(String imagePath) recognize,
  }) async {
    final bytes = await readPhoto(fileName);
    final temporary = await temporaryDirectoryProvider();
    final directory = Directory('${temporary.path}/finance-bill-ocr');
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    await directory.create(recursive: true);
    final image = File(
      '${directory.path}/bill-${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    try {
      await image.writeAsBytes(bytes, flush: true);
      return await recognize(image.path);
    } finally {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }
}

class BillIntelligenceResult {
  const BillIntelligenceResult({
    required this.draft,
    required this.billFileName,
  });

  final BillOcrDraft draft;
  final String billFileName;
}

typedef BillImagePicker = Future<XFile?> Function(ImageSource source);

/// Photo capture and selection. Images are copied into Store's private bills
/// directory before OCR; the temporary picker path is never persisted.
class BillCaptureScreen extends StatefulWidget {
  const BillCaptureScreen({
    super.key,
    required this.keepPhoto,
    required this.readPhoto,
    required this.ocrEngine,
    required this.onConfirm,
    this.pickImage,
    this.photoPreviewBuilder,
    this.temporaryDirectoryProvider,
    this.temporaryPhotoRunner,
  });

  final Future<String> Function(String sourcePath) keepPhoto;
  final Future<Uint8List> Function(String fileName) readPhoto;
  final BillOcrEngine ocrEngine;
  final ValueChanged<BillIntelligenceResult> onConfirm;
  final BillImagePicker? pickImage;
  final Widget Function(Uint8List bytes)? photoPreviewBuilder;
  final Future<Directory> Function()? temporaryDirectoryProvider;
  final BillTemporaryPhotoRunner? temporaryPhotoRunner;

  @override
  State<BillCaptureScreen> createState() => _BillCaptureScreenState();
}

class _BillCaptureScreenState extends State<BillCaptureScreen> {
  BillOcrLanguage _language = BillOcrLanguage.englishAndSinhala;
  bool _busy = false;
  String? _billFileName;
  String? _error;
  String? _recognizedText;

  Future<XFile?> _pick(ImageSource source) =>
      (widget.pickImage ?? _defaultPick)(source);

  Future<XFile?> _defaultPick(ImageSource source) => ImagePicker().pickImage(
        source: source,
        imageQuality: 95,
        maxWidth: 2400,
      );

  Future<String> _withTemporaryPhoto(
    String fileName,
    Future<String> Function(String imagePath) recognize,
  ) {
    final runner = widget.temporaryPhotoRunner ??
        PrivateBillTemporaryPhotoRunner(
          readPhoto: widget.readPhoto,
          temporaryDirectoryProvider:
              widget.temporaryDirectoryProvider ?? getTemporaryDirectory,
        );
    return runner.run(fileName: fileName, recognize: recognize);
  }

  Future<void> _capture(ImageSource source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _recognizedText = null;
    });
    try {
      final image = await _pick(source);
      if (image == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }

      // Keep a private app-owned copy before running OCR. This also ensures
      // the attachment survives the temporary picker cache being cleared.
      final fileName = await widget.keepPhoto(image.path);
      if (!mounted) return;
      setState(() => _billFileName = fileName);

      try {
        final text = await _withTemporaryPhoto(
          fileName,
          (imagePath) => widget.ocrEngine.recognize(
            imagePath: imagePath,
            language: _language,
          ),
        );
        if (!mounted) return;
        setState(() {
          _recognizedText = text;
          _busy = false;
          if (text.trim().isEmpty) {
            _error = 'No readable text was found. Try a clearer photo or enter the text manually.';
          }
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = 'The photo was saved privately, but OCR failed. You can retry or enter text manually.';
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not prepare the encrypted bill photo for local OCR. The saved attachment was not changed.';
      });
    }
  }

  Future<void> _retryOcr() async {
    final fileName = _billFileName;
    if (fileName == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final text = await _withTemporaryPhoto(
        fileName,
        (imagePath) => widget.ocrEngine.recognize(
          imagePath: imagePath,
          language: _language,
        ),
      );
      if (!mounted) return;
      setState(() {
        _recognizedText = text;
        _busy = false;
        if (text.trim().isEmpty) {
          _error = 'No readable text was found. Try another language or enter text manually.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'OCR could not read this image. You can still enter the text manually.';
      });
    }
  }

  Future<void> _enterTextManually() async {
    final controller = TextEditingController(text: _recognizedText ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enter bill text'),
        content: TextField(
          controller: controller,
          minLines: 5,
          maxLines: 12,
          decoration: const InputDecoration(
            hintText: 'Paste or type each bill line on a new line',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Use text'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || !mounted) return;
    setState(() => _recognizedText = text);
    _openReview(text);
  }

  Future<void> _openReview(String text) async {
    final fileName = _billFileName;
    if (fileName == null) return;
    final photoBytes = await widget.readPhoto(fileName);
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (reviewContext) => BillIntelligenceScreen(
          ocrText: text,
          photoBytes: photoBytes,
          photoPreviewBuilder: widget.photoPreviewBuilder,
          onConfirm: (draft) {
            Navigator.of(reviewContext).pop();
            widget.onConfirm(BillIntelligenceResult(
              draft: draft,
              billFileName: fileName,
            ));
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPhoto = _billFileName != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan a bill')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Take a photo or choose a bill image. The image is copied into '
            'this app’s private storage and text recognition runs on this device.',
          ),
          const SizedBox(height: 18),
          DropdownButtonFormField<BillOcrLanguage>(
            value: _language,
            decoration: const InputDecoration(labelText: 'Bill language'),
            items: [
              for (final language in BillOcrLanguage.values)
                DropdownMenuItem(
                  value: language,
                  child: Text(language.label),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) {
                    if (value != null) setState(() => _language = value);
                  },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _capture(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Take photo'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _capture(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Choose photo'),
                ),
              ),
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: 22),
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 8),
            const Center(child: Text('Reading bill on this device…')),
          ],
          if (hasPhoto && !_busy) ...[
            const SizedBox(height: 16),
            Card(
              child: ListTile(
                leading: const Icon(Icons.image_outlined),
                title: const Text('Bill photo saved privately'),
                subtitle: Text(_billFileName!),
                trailing: IconButton(
                  tooltip: 'Read photo again',
                  onPressed: _retryOcr,
                  icon: const Icon(Icons.refresh),
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          if (hasPhoto && !_busy) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _recognizedText == null
                  ? _retryOcr
                  : () => _openReview(_recognizedText!),
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Review extracted items'),
            ),
            OutlinedButton.icon(
              onPressed: _enterTextManually,
              icon: const Icon(Icons.edit_note),
              label: const Text('Enter or correct text manually'),
            ),
          ],
          const SizedBox(height: 18),
          const Text(
            'OCR is not guaranteed to read faded, folded, blurred or thermal '
            'receipts correctly. Check the original photo and verify every '
            'item and the final total before saving an expense.',
            style: TextStyle(fontSize: 12, height: 1.45),
          ),
        ],
      ),
    );
  }
}
