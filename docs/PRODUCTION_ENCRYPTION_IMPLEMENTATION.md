# Production encryption implementation — status and release gates

Status: the implementation is consolidated in draft PR #31, rebased onto the current main branch. Earlier PRs #24 and #30 are superseded for integration. No production financial database has been opened, modified, migrated or deleted.

## Product Owner approval

The Product Owner approved implementation of:
1. SQLCipher protection for the primary local financial database.
2. Authenticated encrypted backup and recovery, including bill-photo attachments and user-selected Google Drive storage.

That approval covers implementation and testing only. It does not authorise merging the implementation, migrating the live financial database, changing repository security settings, or publishing a release. Those actions remain separately gated.

## Implemented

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
- Copies the source database and SQLite sidecars to staging; the original is not modified during export.
- Uses SQLCipher ATTACH + sqlcipher_export() to create a separate encrypted candidate.
- Before activation, compares exact schema objects, table row counts, bounded per-table SHA-256 content digests, user_version and application_id.
- Runs integrity and foreign-key checks, validates safe bill-photo references, and preserves records whose photo was already missing before migration.
- After the app's normal schema upgrade, revalidates every original table, original column definition, original row count and original column value. Newly introduced tables and columns are allowed; original data and relationships must remain unchanged.
- Retains the original database and sidecars until the encrypted Store has reopened and passed the post-upgrade preservation check.
- Uses restartable migration state, free-space preflight, retained originals, and safe recovery after candidate corruption or interrupted activation.
- Cleanup treats sidecar-only WAL/SHM/journal files as retained plaintext state and deletes sidecars before the main file, so a process interruption cannot silently leave orphaned plaintext SQLite sidecars.

### Bill-photo encryption
- Encrypts local bill photographs with AES-256-GCM.
- Derives a separate attachment key from the database DEK using HKDF.
- Binds each ciphertext to its filename using authenticated associated data.
- Builds and validates a separate encrypted candidate directory before activation.
- Uses an authenticated directory manifest and retains plaintext originals until the encrypted Store is verified.
- Decrypts previews in memory; it does not intentionally cache plaintext previews.
- Retires legacy plaintext photo directories by atomic rename before recursive deletion, allowing cleanup to resume after interruption.
- Selected bank-statement PDFs are read into memory for parsing and wiped after import or Activity destruction; the app does not write a plaintext statement PDF into its cache directory.

### Backup and restore
- Uses Argon2id (fixed format-v1 parameters) and AES-256-GCM for user-passphrase-protected backups.
- Uses fresh salt and nonce values and authenticates ciphertext before exposing plaintext.
- Includes referenced bill-photo attachments with SHA-256 verification and safe filename/size checks.
- Exports through Android's document picker so the user can choose a normal Google Drive location.
- Implements merge restore: attachments are staged and encrypted before installation; existing files are never overwritten; conflicting names are remapped; database records are merged transactionally.
- On failed merge, removes staged attachments and refreshes the authenticated manifest so it cannot reference deleted files.
- Restore is a merge, not a destructive full database replacement.

### Release and build controls
- Build jobs use read-only repository permissions and disposable signing keys for PR and non-release smoke tests.
- Production signing and publication require a deliberate manual workflow dispatch with `publish_release=true` and the protected `release` environment.
- R8 rules preserve SQLCipher, WorkManager, AndroidX Startup, Room, PDFBox and Bouncy Castle classes; CI checks the generated rule file.
- The merged APK manifest is audited against an explicit permission allowlist. The inspected release APK requests no `INTERNET` permission and disables Android backup.

## Known limitations and residual risks

- The SQLCipher key briefly crosses the Android-to-Dart method channel as base64 because the selected Flutter SQLCipher package accepts a passphrase string. It is not persisted in plaintext; a native-only database API would reduce exposure in managed memory.
- Backup format v1 is currently in-memory and bounded (12 MiB total plaintext bundle, 5 MiB per attachment). A streaming format is needed for larger datasets.
- Argon2id runtime and memory use must be measured on supported physical devices.
- Flash storage does not guarantee forensic erasure of plaintext blocks after the legacy copies are deleted.
- Interrupted restore can leave unreferenced encrypted photo files. They do not create committed records pointing to missing files; a future orphan-file maintenance pass would reduce storage waste.
- Physical-device testing is still required for Keystore authentication, credential removal, restart, app lock, migration, backup, restore, and Argon2id performance.

## Dependency and platform review

- `sqflite_sqlcipher` is pinned at 3.4.1. Pub.dev lists the package as MIT-licensed and documents SQLCipher 4.x, Android minimum SDK 21, and the required `net.sqlcipher.**` ProGuard keep rule.
- The package uploader is marked unverified on pub.dev. This is a supply-chain risk: the exact resolved package, native Android implementation, transitive SQLCipher/OpenSSL binaries, ABI coverage, and release APK contents require review before production release.
- Runtime validation checks `PRAGMA cipher_version`; CI audits the merged APK manifest and permissions.

## Validation status

- Earlier run 934: Flutter analysis and 139 tests passed; release compilation and manifest audit passed; all four migration integration tests passed. The update-over-existing-install smoke test exposed an R8 WorkManager constructor issue.
- R8 keep rules were expanded to include WorkManager/Room, AndroidX Startup, SQLCipher, PDFBox and Bouncy Castle.
- A later emulator run exposed that the smoke helper did not reliably enter the Android credential prompt when the UI exposed a keypad without an EditText node. The helper now detects the system credential UI.
- Post-upgrade validation now allows newly added schema objects while verifying all original columns and data. A new integration test covers this scenario.
- PR #31's first current-mainline CI attempt exposed a warning treated as a failure by static analysis; the redundant type check has been removed. New exact-head CI validation is running. Physical-device QA has not yet been completed.
- No live financial database has been migrated. No merge has been performed by this workstream.

## Operational rules

- Never use the user's real financial database as the first migration test.
- Before a live migration, require a verified encrypted backup, sufficient free storage, a closed database handle, and a tested recovery path.
- Preserve the original database and plaintext photo directory until the encrypted database and all attachments are independently validated.
- If any check fails, stop and leave the original data recoverable.
- Do not publish or deploy a release without separate explicit approval.

## Release workflow incident

A separate workflow-only draft PR #32 was created so the owner can stop automatic publishing without merging the still-unvalidated encryption implementation. PR #32 changes only `.github/workflows/build-apk.yml`; it does not change application code or financial data. The old main-branch workflow still auto-publishes prereleases after successful main pushes. PR #31 changes this to require a deliberate manual workflow dispatch and protected release-environment approval. Until that workflow change is merged, main-branch builds may publish prereleases automatically. Existing prereleases `build-986` through `build-991` and `build-1010` through `build-1013`, as well as older `build-936`, do not contain this production encryption implementation; do not install them as the encrypted app.
