# Encrypted backup restore

Status: encrypted merge-restore implementation is present in draft PR #31. Automated validation on the exact current-mainline head is pending; physical-device testing is not complete.

## Restore contract

This feature restores an authenticated encrypted backup by **merging** it into the current store. It does not wipe or replace the existing database.

- The encrypted envelope is authenticated and decrypted before any local file or database change.
- The local photo store remains encrypted: restored attachment bytes are re-encrypted before being staged on disk.
- The backup decoder validates the record schema, attachment manifest, filenames, sizes, and SHA-256 hashes.
- Every attachment is staged in a temporary directory under the app's bill-photo directory.
- Existing files are never overwritten. If a filename exists with different bytes, the imported photo receives a new unique name and the imported entry is remapped to it.
- Local bill photos are stored as authenticated AES-256-GCM envelopes using a separate HKDF-derived key; preview uses decrypted bytes in memory, not plaintext cache files.
- Files are renamed into their final locations before the database transaction begins.
- `Store.restore()` merges entries, dues, statement links, accounts, and bill-item records in one SQLite transaction. Newer local records win; conflicting records with the same timestamp abort the transaction.
- If the database transaction fails, files created by this restore attempt are removed. A process interruption may leave orphaned photo files, but it cannot leave committed database rows pointing to files that had not already been installed.
- If the process stops after files are installed but before the database transaction commits, the result is at worst unreferenced orphan photos. Existing records and photos remain untouched.

## Scope and limitations

- This is a merge restore, consistent with the existing `Store.restore()` semantics. It is not a destructive full-database replacement.
- The backup format currently includes entries, dues, statement links, financial accounts, bill-item details, and referenced bill photos. Other app-local operational metadata is not part of format version 1.
- The initial bundle implementation is bounded to 12 MiB total and 5 MiB per photo; larger backups need a streaming format before those limits are raised.
- Orphan-photo garbage collection is not part of this restore path and must never delete a photo unless no live or soft-deleted entry references it.

## Required validation

- Same-name/different-content collision does not overwrite the existing photo and updates the imported record's filename.
- Identical existing photo is reused without duplication.
- Database conflict rolls back the entire record merge and removes newly imported photos.
- Wrong passphrase, invalid manifest, hash mismatch, missing attachment, and unsafe filename cause no local changes.
- Test larger bundles, process interruption, low storage, and physical-device Argon2id performance before release.
