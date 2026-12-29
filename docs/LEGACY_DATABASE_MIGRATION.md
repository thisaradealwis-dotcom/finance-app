# Legacy plaintext database migration — design and release gate

Status: copy-based migration implementation is now present in the feature branch. It has not yet passed the new Android emulator integration test and has not been run on a physical device or against production data.

## Objective

Upgrade an installation whose existing `finance.db` is ordinary SQLite to SQLCipher without losing records, relationships, metadata, or bill photographs. The migration must be restartable and must never encrypt the source file in place.

## Non-negotiable invariants

1. Never open the original plaintext database with the production SQLCipher key.
2. Never modify the original database during export. Work from a staged copy.
3. Preserve the original database and its SQLite sidecars until the encrypted candidate has been reopened and fully validated.
4. Do not create a new empty database when a legacy database exists.
5. Do not replace an existing key or overwrite an encrypted database when authentication, integrity, or validation fails.
6. Do not delete or rename bill-photo files during database migration.
7. No financial values, row contents, passphrases, or key material may enter logs or error messages.
8. A process death at any migration phase must leave either the original database usable or a recoverable staged migration.

## Current implementation

The branch now includes:
- Plaintext SQLite header detection before creating a migration key. A database with an unknown/encrypted header and no key envelope is rejected; no replacement key is generated.
- A persistent `migration_pending` flag in the Android Keystore envelope so the operation can resume after process death.
- Staging copies of the database and SQLite sidecars; source integrity checking and WAL checkpointing on the staged copy only.
- SQLCipher `ATTACH DATABASE` + `sqlcipher_export()` into a separate encrypted candidate.
- Schema-object and table-row-count comparisons, bounded per-table SHA-256 content digests, preservation of `user_version` and `application_id`, integrity checking, foreign-key checking, and bill-photo reference validation.
- A retained plaintext original and same-directory candidate activation. Immediately before cleanup, the active encrypted database is revalidated against the retained plaintext snapshot; the migration-pending marker is cleared only after cleanup succeeds.
- Cleanup detects retained SQLite sidecars even if the main plaintext file was already removed by an interrupted cleanup. WAL/SHM/journal files are deleted before the retained main database so interruption leaves a recoverable main copy.
- A parallel bill-photo directory migration: all legacy photos are encrypted with an HKDF-derived AES-256-GCM key and filename-bound AAD into a separate candidate directory, authenticated against the original, then activated by restartable directory renames. An HMAC-authenticated manifest avoids full photo scans on every startup. Plaintext originals remain until the encrypted Store opens successfully.
- Android integration tests for synthetic migration success and preservation of a pre-existing missing-photo reference.

These are implementation claims, not a completed validation result. The exact current PR head must pass the integration test before this design is considered proven.

## Proposed migration protocol

### 1. Detect and authenticate

- Run before normal `Store.open()`.
- If `finance.db` exists and the active Android Keystore envelope does not, classify it as a legacy candidate; do not attempt a normal keyed open.
- Require the configured device credential before creating or unwrapping a migration key.
- Persist a migration-pending envelope and a small, versioned migration journal. A pending migration must be resumable after process death; it must not be mistaken for a fresh install.

### 2. Stage a consistent source copy

- Ensure no app database handle is open.
- Copy `finance.db` and any `-wal`, `-shm`, or rollback-journal sidecars into a private same-filesystem staging directory.
- Open only the staged copy without a SQLCipher password, allowing SQLite to recover committed WAL content on the staged copy.
- Run `PRAGMA integrity_check`; abort unless the result is exactly `ok`.
- Record schema object names and row counts for every user table. These are validation metadata only; do not log row contents.
- Validate that every non-empty `entries.bill_file` is a safe filename and that its referenced file exists. Do not alter the bill directory.

### 3. Export into a new encrypted candidate

- Create a separate encrypted candidate using SQLCipher's documented `ATTACH DATABASE ... KEY ...` plus `sqlcipher_export()` workflow.
- Do not use a plain SQL dump and do not change the original database's encryption state in place.
- Close both database handles and fsync the candidate before activation.

### 4. Validate the encrypted candidate

- Reopen the candidate with the new random database key.
- Require a non-empty `PRAGMA cipher_version`.
- Require `PRAGMA integrity_check` to return exactly `ok`.
- Compare table/index/trigger/view definitions and per-table row counts against the staged source.
- Run `PRAGMA foreign_key_check` where the schema defines foreign keys.
- Confirm the bill-photo directory and all present referenced files remain unchanged and readable; pre-existing missing-photo references remain unchanged in the database.
- Close the candidate before filesystem activation.

### 5. Crash-safe activation

- Use a same-directory, fsynced journal with explicit phases: `prepared`, `legacy_preserved`, `encrypted_activated`, and `verified`.
- Atomically rename the original database and its sidecars to a clearly named, app-private migration-retention location.
- Atomically rename the validated encrypted candidate to `finance.db`.
- Commit the migration key envelope only after the encrypted database is active.
- Reopen through the normal production `Store.open()` path and repeat integrity and count validation.
- If the process dies, inspect the journal and file/key state before taking action. Never infer that a missing file means a fresh install.

### 6. Retention and cleanup

- Keep the untouched plaintext original until the encrypted database has reopened successfully and all validation checks pass. Revalidate the active encrypted database against the retained plaintext snapshot immediately before deleting the retained copy.
- Only then may the migration cleanup remove the plaintext duplicate. Cleanup must be idempotent and must not touch the active encrypted database or bill photos.
- If cleanup is interrupted, the next launch may retry it after re-validating the active encrypted database.
- Explain to the user that flash storage does not guarantee forensic secure erasure of previously written plaintext pages.

## Required automated tests

- Empty install creates an encrypted database and does not enter migration.
- Existing plaintext database migrates with every table, schema object, row, ID, amount, date, timestamp, deleted flag, relationship, and bill-photo reference preserved.
- WAL-backed committed writes are retained; uncommitted writes are not imported.
- Corrupt source, missing sidecar, unsafe attachment path, attachment symlink/directory, insufficient storage, wrong key, and export failure abort without changing the original. A pre-existing missing-photo reference is preserved without blocking migration.
- Candidate integrity or count mismatch aborts activation.
- Inject process interruption after every journal/file/key transition; next launch resumes or safely rolls back without data loss.
- A database with an existing active key never enters legacy migration.
- Missing encrypted database after initialization never becomes a new empty database.
- Synthetic large database tests measure migration duration and peak storage requirements.

## Physical-device release tests

Run on the supported Android versions, including the user's Android 11 device:
- device credential success, cancellation, removal, and change;
- app force-stop/reboot at each migration phase;
- low-storage and process-kill recovery;
- SQLCipher file-header/cipher-version verification;
- database reopen and full data/attachment validation;
- app update over an existing installation using a disposable synthetic profile first.

## Merge/release gate

PR #31 must remain unmerged until the protocol is implemented, CI passes on the exact PR head, the existing-install update test passes, and the migration has been exercised on a physical device using synthetic data. The user's real financial database must not be used as the first migration test.
