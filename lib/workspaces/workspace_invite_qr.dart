import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'workspace_invite_payload.dart';

/// Renders a server-issued invitation URI. Do not use with an unregistered
/// local token: the recipient must be able to validate it with the invite API.
class WorkspaceInviteQr extends StatelessWidget {
  const WorkspaceInviteQr({
    super.key,
    required this.invitationUri,
    required this.expiresAt,
  });

  final Uri invitationUri;
  final DateTime expiresAt;

  @override
  Widget build(BuildContext context) {
    if (WorkspaceInvitePayload.tokenFromUri(invitationUri) == null) {
      throw ArgumentError.value(invitationUri, 'invitationUri', 'Invalid Finance App invite URI');
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        QrImageView(
          data: invitationUri.toString(),
          version: QrVersions.auto,
          size: 240,
          errorCorrectionLevel: QrErrorCorrectLevel.H,
          backgroundColor: Colors.white,
        ),
        const SizedBox(height: 12),
        Text('Invitation expires ${expiresAt.toLocal()}'),
        const SizedBox(height: 8),
        const Text(
          'Scanning this code only opens an invitation review. It does not grant access.',
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
