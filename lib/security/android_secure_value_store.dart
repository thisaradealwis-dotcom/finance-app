import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_key_vault.dart';

/// Android implementation backed by flutter_secure_storage's encrypted
/// platform storage (RSA-OAEP/AES-GCM by default on Android).
class AndroidSecureValueStore implements SecureValueStore {
  AndroidSecureValueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}
