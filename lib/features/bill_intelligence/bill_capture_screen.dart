import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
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
/// native code. Implementations receive decrypted bytes; if a native engine
/// requires a path, it must use short-lived app-private temporary storage and
/// delete that temporary file in a finally block.
abstract interface class BillOcrEngine {
  Future<String> recognize({
    required Uint8List imageBytes,
    required BillOcrLanguage language,
  });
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

/// Photos are encrypted by Store before OCR. The OCR adapter receives only
/// decrypted bytes in memory; it must not persist a plaintext attachment.
class BillCaptureScreen extends StatefulWidget {
  const BillCaptureScreen({
    super.key,
    required this.keepPhoto,
    required this.readPhotoBytes,
    required this.deletePhoto,
    required this.ocrEngine,
    required this.onConfirm,
    this.pickImage,
    this.photoPreviewBuilder,
  });

  final Future<String> Function(String sourcePath) keepPhoto;
  final Future<Uint8List> Function(String fileName) readPhotoBytes;
  final Future<void> Function(String fileName) deletePhoto;
  final BillOcrEngine ocrEngine;
  final Future<bool> Function(BillIntelligenceResult) onConfirm;
  final BillImagePicker? pickImage;
  final Widget Function(Uint8List bytes)? photoPreviewBuilder;

  @override
  State<BillCaptureScreen> createState() => _BillCaptureScreenState();
}

class _BillCaptureScreenState extends State<BillCaptureScreen> {
  BillOcrLanguage _language = BillOcrLanguage.englishAndSinhala;
  bool _busy = false;
  String? _billFileName;
  Uint8List? _photoBytes;
  bool _attachmentRetained = false;
  String? _error;
  String? _recognizedText;

  Future<XFile?> _pick(ImageSource source) =>
      (widget.pickImage ?? _defaultPick)(source);

  Future<XFile?> _defaultPick(ImageSource source) => ImagePicker().pickImage(
        source: source,
        imageQuality: 95,
        maxWidth: 2400,
      );

  Future<void> _capture(ImageSource source) async {
    if (_busy) return;
    final previousFile = _billFileName;
    if (previousFile != null && !_attachmentRetained) {
      try { await widget.deletePhoto(previousFile); } catch (_) {}
    }
    _attachmentRetained = false;
    setState(() {
      _billFileName = null;
      _photoBytes = null;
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

      // Persist the attachment through Store's encrypted write path first.
      // The temporary picker path is never retained by the application.
      final fileName = await widget.keepPhoto(image.path);
      if (!mounted) {
        try { await widget.deletePhoto(fileName); } catch (_) {}
        return;
      }
      setState(() => _billFileName = fileName);
      final bytes = await widget.readPhotoBytes(fileName);
      if (!mounted) return;
      setState(() => _photoBytes = bytes);

      try {
        final text = await widget.ocrEngine.recognize(
          imageBytes: bytes,
          language: _language,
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
          _error = 'The encrypted photo was saved, but OCR failed. You can retry or enter text manually.';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not save or read the bill photo securely. Check available storage and try again.';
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
      final bytes = _photoBytes ?? await widget.readPhotoBytes(fileName);
      if (!mounted) return;
      _photoBytes = bytes;
      final text = await widget.ocrEngine.recognize(
        imageBytes: bytes,
        language: _language,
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
    final bytes = _photoBytes;
    if (fileName == null || bytes == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (reviewContext) => BillIntelligenceScreen(
          ocrText: text,
          photoBytes: bytes,
          photoPreviewBuilder: widget.photoPreviewBuilder,
          onConfirm: (draft) async {
            Navigator.of(reviewContext).pop();
            final saved = await widget.onConfirm(BillIntelligenceResult(
              draft: draft,
              billFileName: fileName,
            ));
            if (saved) {
              _attachmentRetained = true;
              if (mounted) Navigator.of(context).pop();
            }
            return saved;
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    final fileName = _billFileName;
    if (fileName != null && !_attachmentRetained) {
      unawaited(widget.deletePhoto(fileName).catchError((_) {}));
    }
    super.dispose();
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
            'Take a photo or choose a bill image. The original is stored encrypted; text recognition runs on this device.',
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
                leading: const Icon(Icons.lock_outline),
                title: const Text('Encrypted bill photo saved'),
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
            'OCR is not guaranteed to read faded, folded, blurred or thermal receipts correctly. Check the original photo and verify every item and the final total before saving an expense.',
            style: TextStyle(fontSize: 12, height: 1.45),
          ),
        ],
      ),
    );
  }
}
