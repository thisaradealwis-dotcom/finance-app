# Encrypted backup restore

Status: encrypted merge-restore implementation is present in draft PR #31. Flutter analysis and the full Dart test suite passed on Build #1510 for the restore/QR changes; the latest head is undergoing another CI run. Physical-device testing is not complete.

## Restore contract

This feature restores an authenticated encrypted backup by **merging** it into the current store. It does not wipe or replace the existing database.

- The encrypted envelope is authenticated and decrypted before any local file or database change.
- The local photo store remains encrypted: restored attachment bytes are re-encrypted before being staged on disk.
- The backup decoder validates the record schema, attachment manifest, filenames, sizes, and SHA-256 hashes.
- Every attachment is staged in a temporary directory under the app's bill-photo directory.
- Existing files are never overwritten. If a filename exists with different bytes, the imported photo receives a new unique name and the imported entry is remapped to it.
- Local bill photos are stored as authenticated AES-256-GCM envelopes using a separate HKDF-derived key; preview uses decrypted bytes in memory, not plaintext cache files.
- Files are renamed into their final locations before the database transaction begins.
- `Store.restore()` merges entries, dues, statement links, accounts, bill-item records, SMS source/rule/template/audit/offer metadata, and liability repayment history in one SQLCipher transaction. Newer local records win; conflicting records with the same timestamp abort the transaction. SMS audit history is append-only, and a dismissed offer is never reactivated by an older backup.
- Attachment-name remapping preserves every other backup dataset; generated filenames remain within the Store's 128-character limit.
- Temporary plaintext JSON, decrypted backup payload bytes, and decrypted attachment buffers are cleared after the relevant encryption/restore operation.
- If the database transaction fails, files created by this restore attempt are removed. A process interruption may leave orphaned photo files, but it cannot leave committed database rows pointing to files that had not already been installed.
- If the process stops after files are installed but before the database transaction commits, the result is at worst unreferenced orphan photos. Existing records and photos remain untouched.

## Scope and limitations

- This is a merge restore, consistent with the existing `Store.restore()` semantics. It is not a destructive full-database replacement.
- Backup format version 1 includes entries, dues, statement links, financial accounts, bill-item details, SMS sender approvals/rules/templates/audit/offers, liability repayment history, and referenced bill photos. It excludes pending SMS messages, scan schedules/checkpoints, device-specific settings, and email sender preferences. These exclusions must remain visible to users.
- The initial bundle implementation is bounded to 12 MiB total and 5 MiB per photo; larger backups need a streaming format before those limits are raised.
- Orphan-photo garbage collection is not part of this restore path and must never delete a photo unless no live or soft-deleted entry references it.

## Required validation

- Same-name/different-content collision does not overwrite the existing photo and updates the imported record's filename, including a maximum-length source filename.
- Identical existing photo is reused without duplication.
- Database conflict rolls back the entire record merge and removes newly imported photos.
- Entry remapping preserves all SMS and liability metadata collections.
- Wrong passphrase, invalid manifest, hash mismatch, missing attachment, and unsafe filename cause no local changes.
- Test larger bundles, process interruption, low storage, and physical-device Argon2id performance before release.
