import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'key_envelope.dart';

/// Minimal abstraction keeps key lifecycle tests independent of Android APIs.
abstract interface class SecureValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Stores the device copy of the DEK using the platform secure-storage plugin.
///
/// The recovery envelope is kept separately from the raw key. A recovery
/// passphrase can recreate the same DEK if the device copy is unavailable.
class InvalidRecoveryPassphrase implements Exception {
  const InvalidRecoveryPassphrase();
}

class DeviceKeyVault {
  DeviceKeyVault(this._storage);

  static const String _dataKeyName = 'finance.data_key.v1';
  static const String _envelopeName = 'finance.recovery_envelope.v1';
  static const String _failedAttemptsName = 'finance.unlock.failed_attempts.v1';
  static const String _lockedUntilName = 'finance.unlock.locked_until.v1';

  final SecureValueStore _storage;

  Future<bool> hasRecoveryEnvelope() async =>
      (await _storage.read(_envelopeName)) != null;

  Future<Duration?> unlockLockRemaining({DateTime? now}) async {
    final lockedUntil = int.tryParse(await _storage.read(_lockedUntilName) ?? '') ?? 0;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (lockedUntil <= current) {
      await _storage.write(_lockedUntilName, '0');
      return null;
    }
    return Duration(milliseconds: lockedUntil - current);
  }

  Future<void> recordFailedUnlock({DateTime? now}) async {
    final attempts = (int.tryParse(await _storage.read(_failedAttemptsName) ?? '') ?? 0) + 1;
    await _storage.write(_failedAttemptsName, attempts.toString());
    if (attempts < 5) return;
    final exponent = (attempts - 5).clamp(0, 5).toInt();
    final delaySeconds = (30 * (1 << exponent)).clamp(30, 900).toInt();
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await _storage.write(_lockedUntilName, (current + delaySeconds * 1000).toString());
  }

  Future<void> clearUnlockFailures() async {
    await _storage.write(_failedAttemptsName, '0');
    await _storage.write(_lockedUntilName, '0');
  }

  /// Creates the first key, or verifies and repairs an existing key pair.
  /// It never silently replaces an existing key or envelope.
  Future<List<int>> initialise(String passphrase) async {
    final storedKey = await _storage.read(_dataKeyName);
    final storedEnvelope = await _storage.read(_envelopeName);

    if (storedKey == null && storedEnvelope == null) {
      final (envelope, dataKey) = await KeyEnvelope.create(passphrase);
      // Write the recovery envelope first. If the app is interrupted before
      // the key write, the next launch can recover the exact same DEK.
      await _storage.write(_envelopeName, jsonEncode(envelope.toJson()));
      await _storage.write(_dataKeyName, base64Encode(dataKey));
      return dataKey;
    }

    if (storedEnvelope == null) {
      throw StateError(
        'The local encryption key exists without its recovery envelope. '
        'Do not reset security storage or uninstall the app.',
      );
    }

    final envelope = KeyEnvelope.fromJson(
      Map<String, Object?>.from(jsonDecode(storedEnvelope) as Map),
    );
    late final List<int> recoveredKey;
    try {
      recoveredKey = await envelope.unwrap(passphrase);
    } on SecretBoxAuthenticationError {
      throw const InvalidRecoveryPassphrase();
    }

    if (storedKey == null) {
      await _storage.write(_dataKeyName, base64Encode(recoveredKey));
      return recoveredKey;
    }

    final deviceKey = _decodeKey(storedKey);
    if (!_constantTimeEquals(deviceKey, recoveredKey)) {
      throw StateError(
        'The device key does not match the recovery envelope. '
        'The database has not been opened.',
      );
    }
    return deviceKey;
  }

  /// Rebuilds the device key copy from the recovery envelope.
  Future<List<int>> recover(String passphrase) async {
    final encodedEnvelope = await _storage.read(_envelopeName);
    if (encodedEnvelope == null) {
      throw StateError('No recovery envelope is available on this device.');
    }
    final envelope = KeyEnvelope.fromJson(
      Map<String, Object?>.from(jsonDecode(encodedEnvelope) as Map),
    );
    final key = await envelope.unwrap(passphrase);
    await _storage.write(_dataKeyName, base64Encode(key));
    return key;
  }

  /// Export only the wrapped envelope for inclusion in an encrypted backup.
  /// This value is not a database key and cannot decrypt data without the
  /// recovery passphrase.
  Future<String> recoveryEnvelopeJson() async {
    final value = await _storage.read(_envelopeName);
    if (value == null) throw StateError('Recovery has not been configured.');
    return value;
  }

  static List<int> _decodeKey(String value) {
    try {
      final bytes = base64Decode(value);
      if (bytes.length != 32) throw const FormatException();
      return bytes;
    } on FormatException {
      throw StateError('The stored device encryption key is invalid.');
    }
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
