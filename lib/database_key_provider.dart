import 'package:flutter/services.dart';

/// Retrieves the device-bound SQLCipher key from Android Keystore.
///
/// The native side authenticates with the device credential, unwraps the
/// random database key, and rejects missing or legacy key material. The key is
/// returned only for the current database-open operation.
class DatabaseKeyProvider {
  DatabaseKeyProvider._();

  static const MethodChannel _channel = MethodChannel('finance/database');

  static Future<String> openKey() async {
    try {
      final key = await _channel.invokeMethod<String>('openKey');
      if (key == null || key.isEmpty) {
        throw StateError('Secure database key was not returned.');
      }
      return key;
    } on PlatformException catch (error) {
      throw StateError(_safeMessage(error.code));
    } on MissingPluginException {
      throw StateError(
        'Secure database authentication is unavailable on this build.',
      );
    }
  }

  /// True while a legacy plaintext database is being migrated. The native
  /// envelope keeps this state across process death so migration can resume.
  static Future<bool> migrationPending() async {
    try {
      return await _channel.invokeMethod<bool>('migrationPending') ?? false;
    } on PlatformException {
      throw StateError('Secure database migration state is unavailable.');
    } on MissingPluginException {
      throw StateError('Secure database migration is unavailable on this build.');
    }
  }

  /// Persisted only after SQLCipher successfully opens the database.
  static Future<void> markInitialized() async {
    try {
      await _channel.invokeMethod<void>('markInitialized');
    } on PlatformException {
      throw StateError('Secure database setup could not be completed.');
    } on MissingPluginException {
      throw StateError('Secure database setup is unavailable on this build.');
    }
  }

  static String _safeMessage(String code) => switch (code) {
        'device_credential_required' =>
          'Set a secure device PIN, pattern or password before opening financial records.',
        'authentication_cancelled' =>
          'Authentication was cancelled. Your financial database remains locked.',
        'legacy_database_requires_migration' =>
          'This installation has an existing database that requires the approved encrypted migration. No records were changed.',
        'database_key_unavailable' =>
          'The encrypted database key is unavailable. No replacement key was created.',
        'database_missing' =>
          'The encrypted database is missing. The app did not create an empty replacement.',
        _ => 'The encrypted database could not be unlocked. No records were changed.',
      };
}
