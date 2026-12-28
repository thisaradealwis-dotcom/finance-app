# Production encryption implementation — staged delivery

Status: first implementation slice; not production-ready.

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

## Not implemented yet

- The new encryption primitive is not connected to `Backup.encode/decode` or the Android file chooser.
- Bill photographs are not yet packaged with the backup.
- Google Drive remains a user-selected Storage Access Framework destination; no app server or hidden Drive folder is planned.
- Restore is not yet wired to a temporary database and atomic validation/swap.
- SQLCipher is not yet wired into `Store.open()`; production database access still uses the existing SQLite path.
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
2. Build a versioned archive containing the database export and bill photos, with path/size limits and per-file hashes.
3. Encrypt the complete archive with the recovery passphrase; persist through the Android document picker to the user's selected Google Drive folder.
4. Restore into a separate temporary encrypted database, verify authentication, archive manifest, hashes, schema, foreign keys and data invariants, then expose an explicit user-approved activation step.
5. Add failure-injection tests for wrong key, corrupted file, missing attachment, interrupted write, low storage, process death, and restore rollback.
6. Run CI and physical-device tests. Production migration remains a separate approval gate.
