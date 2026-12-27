# Encrypted Backup V1 — Implementation Contract

Status: required next build stage. This document is a technical contract, not a claim that encrypted backup is implemented.

## Why this is the next priority

The current app has SQLCipher for the live database and AES-GCM for bill-photo files, but the current `Backup` model serialises selected ledger tables as JSON text. It does not produce a portable encrypted recovery package, does not include bill-photo bytes, and does not include all SMS source, rule, pending, audit and promotion tables. A recovery-key envelope alone cannot restore lost financial records.

Do not add cloud upload until local encrypted export and restore are complete and tested.

## V1 scope

- Android, local-first, single-user.
- User-initiated export to a file selected through Android's Storage Access Framework.
- User-initiated restore from a selected backup file.
- No automatic Drive upload, no sync, no account system, no server.
- Existing database and attachment formats remain readable.
- Existing plain-text JSON/CSV exports remain explicitly labelled as human-readable exports, not secure backups.

## Backup package contract

Use a versioned binary container. Do not use an ad-hoc concatenation without explicit lengths and strict bounds.

Logical package fields:
- magic identifier: `FINANCEAPP-BACKUP`
- container version
- KDF identifier and parameters
- random salt
- random 96-bit AES-GCM nonce
- authenticated metadata: app identifier, schema version, export timestamp, payload length
- ciphertext and 128-bit authentication tag

The encrypted payload contains:
1. A consistent SQLCipher database snapshot, not a partial table-by-table JSON export.
2. Every referenced encrypted bill-photo attachment, keyed by its safe attachment ID.
3. A manifest listing each attachment ID, byte length and SHA-256 digest.
4. Database schema/user_version and app format version.
5. A record/table inventory for restore verification.

Security requirements:
- Derive a backup-only key from a user-entered backup passphrase using Argon2id with versioned, bounded parameters. Never reuse or export the live DEK as the backup key.
- Encrypt with AES-256-GCM and a fresh cryptographically secure nonce for every export.
- Authenticate the header and metadata as associated data.
- Never write plaintext snapshots, passphrases, derived keys or decrypted attachments to shared storage.
- Use private app cache for temporary plaintext only when unavoidable; restrict permissions, delete in finally blocks, and document that flash storage deletion cannot be guaranteed.
- Reject unknown versions, oversized lengths, invalid KDF parameters, truncated files, invalid UTF-8 metadata, duplicate attachment IDs and any failed authentication.
- Do not log passphrases, keys, raw financial records or decrypted payloads.

## Consistent snapshot requirements

- Snapshot must include committed data from every application table, including SMS sender policies, template decisions, pending review items, promotional offers, financial accounts, account payments, recurring bills and monthly budgets.
- Include bill-photo attachment bytes and validate that every referenced attachment exists before export.
- Use a database-native consistent backup/snapshot mechanism supported by the installed SQLCipher/sqflite stack. Do not copy the live main database file while WAL writes may be pending.
- Verify snapshot integrity before encrypting and verify its SQLCipher readability after restore.
- Do not delete, rename or overwrite the live database during export.

## Restore contract

1. Select a candidate file and inspect only its bounded public header.
2. Validate magic, version, lengths and KDF cost limits before allocating large buffers or deriving a key.
3. Ask for the backup passphrase; decrypt and authenticate the complete package.
4. Extract only into a private temporary directory.
5. Verify manifest hashes, attachment IDs, database integrity, schema compatibility and required tables.
6. Open the restored database using the restored key in an isolated validation step.
7. Show the user a summary: backup date, record counts, attachment count, and whether it will replace or merge.
8. V1 restore should default to a full replacement only after explicit confirmation and a verified rollback snapshot of the current local database. Never silently merge conflicting financial histories.
9. Activate the restored database atomically. If any step fails, retain the current database and remove temporary files.
10. Re-schedule due reminders and background work only after successful activation.

## UX requirements

- Settings: “Create encrypted backup” and “Restore encrypted backup”.
- Explain that the backup passphrase is separate from the app unlock passphrase unless the user deliberately chooses the same one.
- Warn that losing the backup passphrase makes the backup unrecoverable.
- Show progress and a clear success/failure result.
- Show last successful local export time, filename and package size; do not imply that a file exists if the Storage Access Framework write failed.
- Never call a CSV or clipboard export a backup.
- Do not send backup files to third parties automatically.

## Required tests

Unit tests:
- round-trip encryption/decryption with synthetic data
- wrong passphrase rejected
- ciphertext, tag, header and manifest tampering rejected
- truncated and oversized package rejected before expensive work
- unsupported version and invalid KDF parameters rejected
- duplicate IDs and unsafe attachment names rejected
- empty database and database with all supported tables
- missing attachment and hash mismatch rejected

Integration tests:
- consistent snapshot while writes are queued
- SQLCipher database opens after restore
- all table counts and key constraints match
- bill photos decrypt after restore
- failed restore leaves the current database byte-for-byte usable
- interrupted export/restore cleans temporary state
- legacy schema migration after restore
- reminder and SMS worker scheduling after restore

Target-device tests on Samsung A50 / Android 11:
- export to internal storage and removable/shared storage through SAF
- restore after app data is cleared, using the backup passphrase
- wrong passphrase and corrupted file handling
- low-storage and process-kill behaviour
- verify no plaintext database or attachment is left in shared storage
- verify the restored app unlocks and all synthetic records are present

## Release gate

Do not call backup complete until unit tests, CI, and target-device restore tests pass. Do not enable Google Drive backup or multi-device sync until this local package format is stable and has a documented migration policy.
