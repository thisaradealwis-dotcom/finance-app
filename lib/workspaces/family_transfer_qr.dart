import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'workspace_invite_payload.dart';

/// A QR descriptor for a manual encrypted-backup transfer.
///
/// The random invite token is only a short-lived transfer marker. It does not
/// authenticate a person, authorise membership, or provide remote revocation.
class FamilyTransferQr {
  const FamilyTransferQr._({
    required this.token,
    required this.fingerprint,
    required this.expiresAt,
  });

  static const validity = Duration(hours: 24);
  static final Sha256 _sha256 = Sha256();

  final String token;
  final String fingerprint;
  final DateTime expiresAt;

  static Future<FamilyTransferQr> create({
    required List<int> encryptedFile,
    required DateTime now,
  }) async {
    if (encryptedFile.isEmpty) {
      throw ArgumentError.value(encryptedFile, 'encryptedFile', 'must not be empty');
    }
    final invite = await WorkspaceInvitePayload.create(
      now: now,
      validity: validity,
    );
    final digest = await _sha256.hash(encryptedFile);
    return FamilyTransferQr._(
      token: invite.token,
      fingerprint: base64UrlEncode(digest.bytes).replaceAll('=', ''),
      expiresAt: invite.expiresAt,
    );
  }

  Uri toUri() => Uri(
        scheme: WorkspaceInvitePayload.scheme,
        host: WorkspaceInvitePayload.host,
        queryParameters: {
          'token': token,
          'sha256': fingerprint,
          'expires': expiresAt.millisecondsSinceEpoch.toString(),
        },
      );

  /// Parses and validates structure and expiry. This does not verify identity.
  static FamilyTransferQr? parse(Uri uri, {required DateTime now}) {
    // Accept only the exact transfer URI shape. Unknown fields, fragments,
    // credentials or ports must not be silently ignored by the scanner.
    const expectedKeys = {'token', 'sha256', 'expires'};
    if (uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment ||
        !uri.queryParametersAll.keys.toSet().containsAll(expectedKeys) ||
        uri.queryParametersAll.keys.toSet().difference(expectedKeys).isNotEmpty) {
      return null;
    }
    final token = WorkspaceInvitePayload.tokenFromUri(uri);
    final hashes = uri.queryParametersAll['sha256'];
    final expiries = uri.queryParametersAll['expires'];
    if (token == null ||
        hashes == null ||
        hashes.length != 1 ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(hashes.single) ||
        expiries == null ||
        expiries.length != 1) {
      return null;
    }

    try {
      final fingerprintBytes =
          base64Url.decode(base64Url.normalize(hashes.single));
      final expiryMillis = int.parse(expiries.single);
      if (fingerprintBytes.length != 32 ||
          expiryMillis <= now.millisecondsSinceEpoch) {
        return null;
      }
      return FamilyTransferQr._(
        token: token,
        fingerprint: hashes.single,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(expiryMillis, isUtc: true),
      );
    } on FormatException {
      return null;
    }
  }

  bool isExpired(DateTime now) =>
      now.millisecondsSinceEpoch >= expiresAt.millisecondsSinceEpoch;

  Future<bool> matchesFile(List<int> encryptedFile) async {
    if (encryptedFile.isEmpty) return false;
    final digest = await _sha256.hash(encryptedFile);
    return base64UrlEncode(digest.bytes).replaceAll('=', '') == fingerprint;
  }
}
