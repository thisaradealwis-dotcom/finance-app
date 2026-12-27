import 'dart:convert';

import 'package:finance_app/security/device_key_vault.dart';
import 'package:flutter_test/flutter_test.dart';

class MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  group('DeviceKeyVault', () {
    test('initialises once and validates passphrase on subsequent opens',
        () async {
      final storage = MemorySecureValueStore();
      final vault = DeviceKeyVault(storage);
      expect(await vault.hasRecoveryEnvelope(), isFalse);
      final first = await vault.initialise('a-strong-recovery-passphrase');
      expect(await vault.hasRecoveryEnvelope(), isTrue);
      final second = await vault.initialise('a-strong-recovery-passphrase');

      expect(first, hasLength(32));
      expect(second, equals(first));
      expect(storage.values, contains('finance.data_key.v1'));
      expect(storage.values, contains('finance.recovery_envelope.v1'));
    });

    test('throttles repeated incorrect unlock attempts', () async {
      final storage = MemorySecureValueStore();
      final vault = DeviceKeyVault(storage);
      final now = DateTime.utc(2026, 12, 27);
      for (var i = 0; i < 4; i++) {
        await vault.recordFailedUnlock(now: now);
      }
      expect(await vault.unlockLockRemaining(now: now), isNull);
      await vault.recordFailedUnlock(now: now);
      expect(await vault.unlockLockRemaining(now: now), const Duration(seconds: 30));
      expect(await vault.unlockLockRemaining(now: now.add(const Duration(seconds: 31))), isNull);
    });

    test('recovers missing device key from the wrapped envelope', () async {
      final storage = MemorySecureValueStore();
      final vault = DeviceKeyVault(storage);
      final original = await vault.initialise('a-strong-recovery-passphrase');
      storage.values.remove('finance.data_key.v1');

      final recovered =
          await vault.recover('a-strong-recovery-passphrase');
      expect(recovered, equals(original));
      expect(storage.values, contains('finance.data_key.v1'));
    });

    test('does not overwrite a key when passphrase is incorrect', () async {
      final storage = MemorySecureValueStore();
      final vault = DeviceKeyVault(storage);
      final original = await vault.initialise('a-strong-recovery-passphrase');

      await expectLater(
        vault.initialise('a-different-recovery-passphrase'),
        throwsA(anything),
      );
      expect(
        base64Decode(storage.values['finance.data_key.v1']!),
        equals(original),
      );
    });

    test('fails closed when the device key has no recovery envelope',
        () async {
      final storage = MemorySecureValueStore()
        ..values['finance.data_key.v1'] = base64Encode(List<int>.filled(32, 1));
      final vault = DeviceKeyVault(storage);

      await expectLater(
        vault.initialise('a-strong-recovery-passphrase'),
        throwsStateError,
      );
    });
  });
}
