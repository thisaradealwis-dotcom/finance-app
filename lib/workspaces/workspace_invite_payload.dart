import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Creates high-entropy invitation secrets for a future authenticated invite
/// service. This class does not create membership or authorise financial access.
///
/// The caller must persist [tokenDigest] with the invitation service before
/// showing [uri] to another person. The raw token must never be persisted in
/// the local database, logs, analytics or backup.
class WorkspaceInvitePayload {
  const WorkspaceInvitePayload._({
    required this.token,
    required this.tokenDigest,
    required this.createdAt,
    required this.expiresAt,
  });

  static const scheme = 'financeapp';
  static const host = 'invite';
  static const defaultValidity = Duration(hours: 24);
  static const maximumValidity = Duration(days: 7);

  final String token;
  final String tokenDigest;
  final DateTime createdAt;
  final DateTime expiresAt;

  Uri get uri => Uri(
        scheme: scheme,
        host: host,
        queryParameters: {'token': token},
      );

  static Future<WorkspaceInvitePayload> create({
    required DateTime now,
    Duration validity = defaultValidity,
  }) async {
    if (validity <= Duration.zero || validity > maximumValidity) {
      throw ArgumentError.value(validity, 'validity', 'must be greater than zero and no more than 7 days');
    }

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final token = base64UrlEncode(bytes).replaceAll('=', '');
    final digest = await Sha256().hash(utf8.encode(token));
    final tokenDigest = base64UrlEncode(digest.bytes).replaceAll('=', '');

    return WorkspaceInvitePayload._(
      token: token,
      tokenDigest: tokenDigest,
      createdAt: now.toUtc(),
      expiresAt: now.toUtc().add(validity),
    );
  }

  /// Returns only a well-formed invitation secret. This is parsing, not
  /// validation: the server must verify the digest, expiry, status and role.
  static String? tokenFromUri(Uri uri) {
    if (uri.scheme != scheme || uri.host != host || uri.path.isNotEmpty) {
      return null;
    }
    final values = uri.queryParametersAll['token'];
    if (values == null || values.length != 1) return null;
    final token = values.single;
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token)) return null;

    try {
      final decoded = base64Url.decode(base64Url.normalize(token));
      return decoded.length == 32 ? token : null;
    } on FormatException {
      return null;
    }
  }
}
