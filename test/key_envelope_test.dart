import 'dart:convert';

import 'package:finance_app/security/key_envelope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';

void main() {
  group('KeyEnvelope', () {
    test('wraps and recovers a 256-bit data key', () async {
      final (envelope, originalKey) =
          await KeyEnvelope.create('a-strong-recovery-passphrase');
      final restoredKey = await envelope.unwrap('a-strong-recovery-passphrase');

      expect(originalKey, hasLength(32));
      expect(restoredKey, equals(originalKey));
      expect(envelope.toJson()['kdf'], 'argon2id');
      expect(envelope.toJson()['version'], 1);
    });

    test('rejects a wrong recovery passphrase', () async {
      final (envelope, _) =
          await KeyEnvelope.create('a-strong-recovery-passphrase');

      expect(
        () => envelope.unwrap('a-different-recovery-passphrase'),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });

    test('rejects modified authenticated ciphertext', () async {
      final (envelope, _) =
          await KeyEnvelope.create('a-strong-recovery-passphrase');
      final json = Map<String, Object?>.from(envelope.toJson());
      final bytes = base64Decode(json['cipher_text']! as String);
      bytes[0] ^= 1;
      json['cipher_text'] = base64Encode(bytes);
      final modified = KeyEnvelope.fromJson(json);

      expect(
        () => modified.unwrap('a-strong-recovery-passphrase'),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });

    test('rejects unsupported envelope versions and weak passphrases', () async {
      final (envelope, _) =
          await KeyEnvelope.create('a-strong-recovery-passphrase');
      final json = Map<String, Object?>.from(envelope.toJson());
      json['version'] = 99;

      expect(() => KeyEnvelope.fromJson(json), throwsFormatException);
      expect(
        () => KeyEnvelope.create('short'),
        throwsArgumentError,
      );
    });
  });
}
