import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'workspace_invite_payload.dart';

/// Reads a Finance App invite token. It never accepts the invitation or grants
/// access; the caller must authenticate the user and ask the invite service.
class WorkspaceInviteScanner extends StatefulWidget {
  const WorkspaceInviteScanner({
    super.key,
    required this.onToken,
  });

  final ValueChanged<String> onToken;

  @override
  State<WorkspaceInviteScanner> createState() => _WorkspaceInviteScannerState();
}

class _WorkspaceInviteScannerState extends State<WorkspaceInviteScanner> {
  bool _handled = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;
      final token = WorkspaceInvitePayload.tokenFromUri(Uri.tryParse(raw) ?? Uri());
      if (token == null) continue;
      _handled = true;
      widget.onToken(token);
      return;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scan family invitation')),
        body: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(onDetect: _onDetect),
            IgnorePointer(
              child: Center(
                child: Container(
                  width: 260,
                  height: 260,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white, width: 3),
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ),
            const Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Point your camera at a Finance App invitation QR code.',
                  style: TextStyle(color: Colors.white, backgroundColor: Colors.black54),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
      );
}
