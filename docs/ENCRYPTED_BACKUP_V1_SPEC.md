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
- magic identifier: `FNBK`
- container version
- KDF identifier and parameters
- random salt
- random 96-bit AES-GCM nonce
- authenticated public header: container version, KDF parameters, salt, nonce and payload length; app identifier, schema version and export timestamp are inside the encrypted payload
- ciphertext and 128-bit authentication tag

The encrypted payload contains:
1. A consistent logical snapshot of every application table, captured inside one SQLite read transaction. This is intentionally portable across installations and does not copy SQLCipher's live main/WAL files.
2. Every referenced bill-photo attachment, decrypted only in memory while constructing the payload; the outer AES-GCM package protects it in transit and at rest, and restore re-encrypts each attachment with the current installation's DEK.
3. A manifest listing each attachment ID and SHA-256 digest.
4. Database schema/user_version and app format version.
5. A complete table inventory for restore verification.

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
- Capture every application table inside a single SQLite read transaction. Do not copy the live main database file while WAL writes may be pending.
- Restore only when the backup schema version and complete table inventory match the current app. Validate every table name, column name, row shape, attachment ID and attachment hash before changing live data.
- Re-encrypt restored attachment bytes with the active local DEK. Use a staged attachment directory and rollback directory around the single database replacement transaction.
- Do not delete, rename or overwrite the live database during export.

## Restore contract

1. Select a candidate file and inspect only its bounded public header.
2. Validate magic, version, lengths and fixed KDF parameters before deriving a key.
3. Ask for the backup passphrase; decrypt and authenticate the complete package.
4. Validate manifest hashes, attachment IDs, schema version, complete table inventory and every row's column names.
5. Show the user a summary: backup date, database row count and attachment count.
6. Require explicit confirmation before replacing all current app tables.
7. Stage and re-encrypt attachments in a private sibling directory, then swap the attachment directory and replace all table rows in one database transaction. Roll back the attachment directory if the database transaction fails.
8. Re-schedule due reminders only after successful activation.

## UX requirements

- Settings: “Create encrypted backup” and “Restore encrypted backup”.
- Explain that the backup passphrase is separate from the app unlock passphrase unless the user deliberately chooses the same one.
- Warn that losing the backup passphrase makes the backup unrecoverable.
- Show a clear success/failure result and never report success unless Android confirms the selected document was written.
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


## Implementation note

The implementation uses a versioned logical database snapshot rather than embedding a SQLCipher database file. This avoids copying live database/WAL files, allows the package to be restored after a fresh installation with a new local DEK, and lets bill photos be re-encrypted under the new DEK. Restore currently requires the exact schema version and table inventory; cross-version migration of backup packages is intentionally not enabled in V1. Attachments receive fresh filenames during restore so interrupted restore operations cannot overwrite files still referenced by the existing database. On startup, unreferenced attachment files and stale staging directories are cleaned up.
