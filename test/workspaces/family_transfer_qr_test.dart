import 'dart:convert';

import 'package:finance_app/workspaces/family_transfer_qr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 31, 12);
  const encryptedFile = <int>[1, 7, 9, 13, 21, 34, 55];

  test('creates a QR descriptor bound to the exact encrypted file', () async {
    final payload = await FamilyTransferQr.create(
      encryptedFile: encryptedFile,
      now: now,
    );

    expect(payload.expiresAt, now.add(const Duration(hours: 24)));
    expect(payload.fingerprint, hasLength(43));
    expect(
      base64Url.decode(base64Url.normalize(payload.fingerprint)),
      hasLength(32),
    );
    expect(await payload.matchesFile(encryptedFile), isTrue);
    expect(await payload.matchesFile([...encryptedFile, 89]), isFalse);
  });

  test('round-trips a QR and rejects an expired invitation', () async {
    final payload = await FamilyTransferQr.create(
      encryptedFile: encryptedFile,
      now: now,
    );
    final parsed = FamilyTransferQr.parse(payload.toUri(), now: now);

    expect(parsed, isNotNull);
    expect(parsed!.token, payload.token);
    expect(parsed.fingerprint, payload.fingerprint);
    expect(parsed.expiresAt, payload.expiresAt);
    expect(
      FamilyTransferQr.parse(payload.toUri(), now: payload.expiresAt),
      isNull,
    );
  });

  test('rejects duplicate, malformed and foreign QR parameters', () async {
    final payload = await FamilyTransferQr.create(
      encryptedFile: encryptedFile,
      now: now,
    );
    final uri = payload.toUri();
    final duplicateHash = Uri.parse(
      '${uri.toString()}&sha256=${payload.fingerprint}',
    );
    final malformedHash = Uri(
      scheme: uri.scheme,
      host: uri.host,
      queryParameters: {
        'token': payload.token,
        'sha256': 'not-a-hash',
        'expires': payload.expiresAt.millisecondsSinceEpoch.toString(),
      },
    );

    expect(FamilyTransferQr.parse(duplicateHash, now: now), isNull);
    expect(FamilyTransferQr.parse(malformedHash, now: now), isNull);
    expect(
      FamilyTransferQr.parse(
        Uri.parse('${uri.toString()}&unexpected=value'),
        now: now,
      ),
      isNull,
    );
    expect(
      FamilyTransferQr.parse(Uri.parse('${uri.toString()}#fragment'), now: now),
      isNull,
    );
    expect(
      FamilyTransferQr.parse(
        Uri.parse('https://example.com/?${uri.query}'),
        now: now,
      ),
      isNull,
    );
  });

  test('does not create a QR for an empty encrypted file', () async {
    await expectLater(
      FamilyTransferQr.create(encryptedFile: const [], now: now),
      throwsArgumentError,
    );
  });
}
