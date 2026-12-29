# Production encryption implementation — status and release gates

Status: implementation is present in PR #24. The Product Owner has approved the eventual merge and encryption migration. The branch is not yet technically ready for either action because exact-head automated validation and physical-device testing remain incomplete.

## Product Owner approval

The Product Owner approved:
1. SQLCipher protection for the primary local financial database.
2. Authenticated encrypted backup and recovery, including bill-photo attachments and user-selected Google Drive storage.
3. Eventual merge of PR #24 and migration of the existing local financial database.

Approval does not waive validation gates. No live financial database has been opened, modified, migrated, or deleted by this branch. No merge or release has been performed.

## Implemented in PR #24

### Database encryption and key management
- Replaces the production SQLite driver with SQLCipher.
- Uses a random 256-bit database DEK wrapped by an authentication-bound Android Keystore AES-GCM key.
- Stores only the wrapped key envelope in app-private no-backup storage.
- Requires device credential authentication before unwrapping the DEK.
- Rejects an unknown/encrypted database without its key envelope; it never silently creates a replacement key for an established encrypted database.
- Checks SQLCipher runtime availability before exposing the Store.

### Existing plaintext database migration
- Detects the legacy SQLite file by its SQLite header.
- Creates a migration key and persists a migration-pending state.
- Copies the source database and SQLite sidecars to staging; the original is not opened with the production key or modified during export.
- Uses SQLCipher ATTACH + sqlcipher_export() to create a separate encrypted candidate.
- Compares schema objects, table row counts, bounded per-table SHA-256 content digests, user_version and application_id.
- Runs integrity and foreign-key checks, validates safe bill-photo references, and preserves records whose photo was already missing before migration.
- Preserves the original database and sidecars until the encrypted Store has reopened, passed validation, and the encrypted database has been revalidated against the retained plaintext snapshot immediately before cleanup. The migration-pending marker is cleared only after cleanup succeeds.
- Uses restartable migration state and recovery paths for interrupted activation.

### Bill-photo encryption
- Encrypts local bill photographs with AES-256-GCM.
- Derives a separate attachment key from the database DEK using HKDF.
- Binds each ciphertext to its filename using authenticated associated data.
- Builds and validates a separate encrypted candidate directory before activation.
- Uses an authenticated directory manifest and retains plaintext originals until the encrypted Store is verified.
- Decrypts previews in memory; it does not intentionally cache plaintext previews.
- Selected bank-statement PDFs are read into memory for parsing and wiped after import or Activity destruction; the app does not write a plaintext statement PDF into its cache directory.

### Backup and restore
- Uses Argon2id (fixed format-v1 parameters) and AES-256-GCM for user-passphrase-protected backups.
- Uses fresh salt and nonce values and authenticates ciphertext before exposing plaintext.
- Includes referenced bill-photo attachments with SHA-256 verification and safe filename/size checks.
- Exports through Android's document picker so the user can choose a normal Google Drive location.
- Implements merge restore: attachments are staged and encrypted before installation; existing files are never overwritten; conflicting names are remapped; database records are merged transactionally.
- Restore is a merge, not a destructive full database replacement.

## Known limitations and residual risks

- The SQLCipher key briefly crosses the Android-to-Dart method channel as base64 because the selected Flutter SQLCipher package accepts a passphrase string. It is not persisted in plaintext; a native-only database API would reduce exposure in managed memory.
- Backup format v1 is currently in-memory and bounded (12 MiB total plaintext bundle, 5 MiB per attachment). A streaming format is needed for larger datasets.
- Argon2id runtime and memory use must be measured on supported physical devices.
- Flash storage does not guarantee forensic erasure of plaintext blocks after the legacy copies are deleted.
- Interrupted restore can leave unreferenced encrypted photo files. This does not create committed records pointing to missing files, but orphan cleanup and failure-injection coverage remain required.
- Existing app-lock and SQLCipher authentication lifecycles must be verified together, including device credential removal and app background/resume.
- Android manifest, dependency ABI/size, release shrinking/ProGuard, and network/data-flow behavior must be checked on the exact release candidate.


## Dependency and platform review

- `sqflite_sqlcipher` is pinned at 3.4.1 in the dependency lockfile. Pub.dev lists the package as MIT-licensed and documents SQLCipher 4.x, Android minimum SDK 21, and the required `net.sqlcipher.**` ProGuard keep rule.
- The package uploader is marked unverified on pub.dev. This is a supply-chain risk, not a reason to ignore source review: the exact resolved package, native Android implementation, transitive SQLCipher/OpenSSL binaries, ABI coverage, and release APK contents must be reviewed before production release.
- The build workflow generates the documented ProGuard rule and verifies `PRAGMA cipher_version` at runtime.

## Validation still required

1. Flutter analysis and complete test suite on the exact PR #24 head.
2. Android release APK build and merged manifest/permission audit.
3. Emulator integration test covering migration success, missing/corrupt attachment failure, and preservation of the source.
4. Failure-injection tests for interruption at every migration journal/file/key transition, WAL recovery, low storage, and candidate mismatch.
5. Backup tests for wrong passphrase, tampering, missing attachment, unsafe path, collision handling, transaction rollback, and process interruption.
6. Android emulator app smoke test and update-over-existing-install test using disposable synthetic data.
7. Physical-device testing on Android 11 and other supported versions for Keystore authentication, key invalidation, restart, app lock, migration, backup, restore, and Argon2id performance.
8. Independent review of key lifecycle, temporary plaintext handling, migration rollback, and cleanup.

## Operational rules

- Never use the user's real financial database as the first migration test.
- Before a live migration, require a verified encrypted backup, sufficient free storage, a closed database handle, and a tested recovery path.
- Preserve the original database and plaintext photo directory until the encrypted database and all attachments are independently validated.
- If any check fails, stop and leave the original data recoverable.
- Do not publish or deploy a release without a separate explicit release approval.
