# Production encryption implementation — staged delivery

Status: implementation in progress; not production-ready.

## Product Owner approval

The Product Owner approved development of both:
1. SQLCipher protection for the primary local financial database.
2. Authenticated encrypted backup and recovery, including bill-photo attachments and user-selected Google Drive storage.

This branch is preparation only. It does not alter the live database, invoke a migration, change release/signing settings, or publish an APK.

## Implemented in this slice

- Adds the `cryptography` package.
- Adds `BackupEncryption`, a versioned authenticated-encryption envelope using Argon2id (19 MiB, two iterations, one lane) and AES-256-GCM.
- Generates a fresh random salt for each backup and relies on the AES-GCM implementation to generate a fresh nonce.
- Authenticates the encrypted payload before returning plaintext.
- Rejects unsupported KDF parameters before key derivation, limits payload size, and returns a generic authentication error for a wrong passphrase or damaged ciphertext.
- Adds synthetic tests for round-trip, fresh salt/nonce, wrong passphrase, ciphertext tampering, unsupported KDF parameters, and passphrase length.
- Adds a versioned backup bundle that includes all referenced bill photos, with SHA-256 checksums, safe filename validation, missing-file rejection, and bounded size limits.
- Adds UI to create an encrypted backup in the user's chosen document location and verify an encrypted backup without changing local records.
- Replaces the production `sqflite` import with `sqflite_sqlcipher` and opens `finance.db` with a random 256-bit key.
- Verifies `PRAGMA cipher_version` returns a SQLCipher version before the store is exposed; an empty/unsupported result fails closed.
- Adds an Android Keystore AES-GCM key envelope stored under `noBackupFilesDir`; key release requires successful device-credential authentication.
- Adds a fail-closed legacy-database check: an existing `finance.db` without the matching wrapped key is not opened or overwritten. A missing database after initialization is also rejected.
- Persists the database-initialized marker only after SQLCipher successfully opens the database; this handles a first-launch interruption without silently replacing an established key.

## Not implemented yet

- Encrypted export is connected to the existing Android document chooser. Google Drive can be selected by the user through Android's Storage Access Framework; the app does not require an app-owned Drive folder or server.
- Encrypted backup verification is available, but restore activation is not yet enabled. It currently validates authentication, records, attachment references and photo hashes without changing local records.
- The current bundle is in-memory and capped at 12 MiB before encryption (5 MiB per attachment) to stay within the existing 20 MiB Android file-read limit. Streaming support and device-memory profiling are required before increasing this.
- SQLCipher 3.4.1 requires Dart 3.9+ and Flutter 3.35+; the repository CI currently uses Flutter 3.50.4. The app SDK lower bound has been raised accordingly. The package also documents a required Android ProGuard keep rule.
- Existing plaintext databases are deliberately blocked by the new opener until the separately reviewed copy-based migration is implemented. This branch must not be merged or released while this gate would lock out existing users.
- The DEK briefly crosses the Android-to-Dart method channel as base64 because the current SQLCipher plugin accepts a passphrase string. It is not persisted in plaintext, but a future native-only key interface would reduce key exposure in managed memory.
- The new SQLCipher driver and native key provider still require a current-head CI build and physical-device authentication tests.
- The Android Keystore POC remains isolated in PR #18 and has not been promoted into production key management.
- No production database has been opened, encrypted, copied, or migrated by this branch.

## Security decisions and gates

- Recovery passphrase is used exactly as entered; it is not trimmed or normalised. The UI must warn users to store it safely.
- Losing both the old device and recovery passphrase means the backup cannot be recovered. There is no vendor master key.
- KDF parameters are fixed for format version 1 to prevent attacker-controlled memory/CPU settings.
- The current KDF settings are a starting point and require timing/memory tests on supported Android devices before release.
- The primitive currently buffers the payload in memory. A streaming archive/encryption design is required before large backups are supported.
- Do not merge or release this branch until integration, attachment integrity, restore atomicity, physical-device testing, and independent security review pass.

## Next implementation steps

1. Integrate the SQLCipher database driver and authenticated Android Keystore key provider; keep a fail-closed migration gate for existing plaintext databases.
2. Add a streaming archive format and stress tests for larger record sets and attachments.
3. Build a temporary encrypted restore database, validate schema, foreign keys, record counts, attachments and integrity, then expose an explicit activation step.
4. Complete current-head SQLCipher CI and physical-device key-authentication testing; keep the fail-closed legacy database gate in place.
5. Implement copy-based migration of legacy plaintext databases only after encrypted backup export and temporary restore validation are complete.
6. Add failure-injection tests for wrong key, corrupted file, missing attachment, interrupted write, low storage, process death, and restore rollback.
7. Run CI and physical-device tests. Production migration remains a separate approval gate.
