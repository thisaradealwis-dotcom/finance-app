# Finance App: Security, Backup and Multi-device Architecture

Status: approved architecture. Initial SQLCipher, passphrase unlock and encrypted attachment integration are now present on the feature branch, but CI and target-device verification are still pending. Drive backup and multi-device sync are not implemented.

## Approved decisions

- Local encrypted database is the primary source of truth on each device.
- Two or more phones support synchronisation as well as backup and restore.
- A user-controlled recovery passphrase protects recovery of the data-encryption key.
- Database, attachments and backup manifests are encrypted on-device before upload.
- Google Drive stores ciphertext only. No plaintext transaction data, photos, passphrases or unwrapped keys are uploaded.
- Automatic SMS import is weekly, scanning the previous seven days. Initial import supports all available messages and selectable date ranges.
- Unknown senders and unknown message formats go to a review queue. No unknown format is silently booked as income or expense.
- All work remains on `improve-existing-features-dec26`; do not merge to `main` without explicit approval.

## Security design

1. Generate a cryptographically random data-encryption key (DEK).
2. Protect the local DEK with Android Keystore-backed storage.
3. Derive a key-encryption key from the recovery passphrase using a memory-hard KDF where supported (prefer Argon2id; otherwise use a reviewed, parameterised PBKDF2-HMAC-SHA-256 implementation).
4. Wrap the DEK with authenticated encryption (AES-256-GCM), using a fresh random nonce and a versioned envelope.
5. Store only the wrapped DEK, KDF parameters, salt, nonce and format version in backup metadata. Never store the passphrase.
6. Use SQLCipher for SQLite at-rest encryption. Migrate the existing plaintext database transactionally: create encrypted database, copy and validate all records, verify counts and integrity, then retain a recoverable rollback copy until success is confirmed. Never delete the legacy database before validation.
7. Encrypt bill photos and other attachments with authenticated encryption. Use unique nonces and bind attachment IDs and format version as authenticated associated data.
8. Redact secrets and financial identifiers from logs and crash reports.

## Backup and restore

- Create a consistent SQLite snapshot in a transaction.
- Include all attachment ciphertext and a manifest with record/attachment IDs, sizes, hashes, schema version, app version and creation time.
- Upload ciphertext to the user's Google Drive app data folder using the minimum OAuth scopes.
- Verify uploaded object size and cryptographic hash.
- Keep multiple immutable backup generations; do not overwrite the only known-good backup.
- Restore into a temporary location, verify manifest, hashes, authentication tags, schema compatibility and database integrity, then atomically activate it.
- Missing or corrupt photos must be reported; never silently restore dangling attachment references.

## Multi-device sync

- Give each device a stable device ID and each record a globally unique ID.
- Keep a per-record revision, updated timestamp, deletion tombstone and origin device ID.
- Exchange encrypted change batches, not a shared live SQLite file.
- Make uploads and downloads idempotent.
- Detect concurrent edits. Do not use last-write-wins for conflicting financial edits without user-visible conflict handling.
- A device must remain usable offline; pending changes remain queued until sync succeeds.
- Google Drive backup is not itself a real-time sync engine. Use a separate authenticated sync service or a carefully designed Drive change-log protocol. Never let two devices edit one shared database file.

## SMS import

- Initial/manual scan: all available messages, last 7/30/90 days, or a custom date range.
- Automated scan: weekly, previous seven days, plus a small overlap window to catch delayed messages. Stable message IDs and database uniqueness prevent duplicates.
- Store minimal source evidence. Exclude OTPs, passwords, PINs, CVVs and full account/card numbers.
- Parse deterministic, bank/sender-specific rules first.
- Unknown sender or unknown template: quarantine as a review item; mask sensitive data; let the user identify bank, message type and transaction direction.
- Only promote a new parsing rule after user confirmation and regression tests.
- Distinguish purchase, salary/credit, debit, transfer, card repayment, refund/reversal and bill payment. Transfers and card repayments must not be double-counted as income/expense.

## Implementation status (2026-12-27)

Implemented in source on the feature branch, pending CI and device verification:
- Versioned Argon2id/AES-256-GCM recovery envelope for a random 256-bit DEK.
- Device key vault backed by Android encrypted secure storage; startup requires the recovery passphrase and verifies the envelope before opening records. Failed local unlock attempts are throttled after five failures with an increasing delay (30 seconds up to 15 minutes).
- SQLCipher is now the Store production open path. Existing plaintext SQLite is migrated through `sqlcipher_export` to a temporary encrypted database, integrity-checked, then atomically swapped with a rollback copy retained until successful reopen.
- Native WorkManager opens the same SQLCipher database. Its DEK copy is wrapped by a non-exportable Android Keystore AES-GCM key; raw DEK bytes are not written directly to SharedPreferences.
- Bill-photo writes and reads use AES-256-GCM with attachment-ID authenticated data. Startup migration encrypts legacy files and uses per-file rollback copies.
- Recovery envelope can be copied during first-time setup. The envelope is not a database backup; encrypted database backup and restore are still absent.
- Android Auto Backup is disabled by the build workflow.
- Unit tests cover the key envelope, vault and attachment cryptography; the Store attachment integration test is newly added and awaits CI.

Not implemented:
- Biometric convenience unlock, background session timeout and multi-user identity/authentication.
- Encrypted cloud backup, Google Drive integration, multi-device sync and conflict handling.
- Server API, admin routes, server-side authorisation or API rate limiting.
- A committed dependency lockfile and complete dependency vulnerability triage.

Security status:
- Treat encryption as implementation-in-progress until the current CI build passes and the migration, recovery and worker are tested on the target Android device.
- Manual clipboard backup remains plaintext and excludes bill photos.
- Do not enter real financial data or uninstall the app while validating this migration.

## Delivery gates

1. SQLCipher integration and tested legacy database migration.
2. Key lifecycle, passphrase recovery, lockout/rate limiting and recovery tests.
3. Encrypted attachment storage and encrypted backup package.
4. Google Drive OAuth, upload verification, versioned restore and corruption tests.
5. Multi-device sync protocol, conflict handling and offline queue.
6. Configurable SMS range import and regression tests.
7. Verify weekly WorkManager scheduling, permission handling, missed-run overlap and Android battery/OEM behaviour on the target device.
8. Unknown sender review queue and approved parser rules.

Do not describe the app as production-ready until these gates have passed, including tests on the target Android device.


## SMS source governance (implementation phase)
- Sender records are discovered locally and start in pending status.
- The user can approve, return to pending (disapprove), pause, block or remove a sender configuration.
- Removing a source configuration never deletes historical transactions.
- Promotions are retained in a separate offers view and never create ledger entries. Explicitly blocked senders remain excluded.
- Sender approval is a coarse sender-level gate. Per-message-type permissions, explicitly approved template fingerprints and local decision audit history are implemented; cross-device policy sync remains future work.
- Android's READ_SMS permission is still granted or denied at OS level; these controls are app-level filtering only.


## Per-sender SMS message-type policy
- Each approved sender has independent rules for purchases, utility payments, incoming/outgoing transfers, refunds/reversals, card repayments, bill notices and unknown messages.
- Rules are allow, review or ignore. New rules default to review; security/OTP is hard-excluded and cannot be authorised.
- Promotions are handled in the separate offers view and are not controlled by financial transaction rules.
- Allow means a recognised parser may prepare an item for user confirmation; it does not silently post a ledger transaction.
- Rules remain local to this phone until encrypted multi-device settings sync is implemented.


## SMS intelligence persistence (feature branch)
- Message layouts are normalised into sender-scoped fingerprints after amounts, dates, times, long numeric references and URLs are replaced. An explicitly approved template can classify later messages from that sender; it does not create a parser or bypass sender approval.
- A recognised parser result remains pending user confirmation. Unrecognised or unsupported templates remain in review.
- SMS audit history stores sender key, fingerprint, message type, decision, reason and timestamp. It does not store the raw SMS body.
- Promotional offers are stored in a separate local table with masked body text, deduplicated by sender/template/timestamp, and can be dismissed. They never create financial entries.
- These new tables are currently local SQLite data. They are not yet encrypted, included in backup, or synchronised between phones.

## Weekly background SMS capture (pre-production testing)
- A unique Android WorkManager job is scheduled when the app starts. It requests a seven-day periodic interval and a battery-not-low constraint; Android may delay execution because of Doze, battery optimisation or manufacturer policy.
- Each run scans the previous ten days to provide a three-day overlap for delayed execution. A deterministic message key and SQLite primary key make repeated scans idempotent.
- The worker requires the user to have granted Android READ_SMS permission. If permission is absent, it exits without reading messages; the foreground SMS screen remains available to request permission. A one-time “Test background scan now” control queues the same worker for immediate device testing.
- The worker excludes messages matching common OTP/security wording and masks links and long numeric sequences before writing to the local pending queue. It never creates income/expense ledger entries.
- The foreground SMS screen merges queued messages with the live inbox by sender and timestamp, preferring the original inbox body so existing transaction IDs remain stable. Existing sender approval, message-type rules, template recognition, offer separation and user confirmation remain authoritative.
- Pending financial messages remain queued until imported, ignored, or dismissed. Promotions are moved to the separate offers table. Repeated scans do not create duplicate queue rows.
- This is a pre-production implementation. The current Store still uses standard SQLite; SQLCipher is a dependency only and has not replaced the active database engine. The queue and masked message content are therefore not encrypted at rest. Use synthetic/test messages only until SQLCipher migration and target-device testing are complete.


## Security activation update — 2026-12-27

The feature branch now wires the existing Argon2id/AES-GCM recovery envelope and Android secure storage into a passphrase-gated startup flow. The database opening path uses the SQLCipher plugin with the random 256-bit data key encoded for the SQLCipher password. Existing plaintext SQLite files are migrated through SQLCipher's `sqlcipher_export` into a temporary encrypted database, integrity-checked, then swapped into place with a rollback copy retained until the encrypted database is reopened successfully.

Bill-photo writes and reads now use the existing AES-256-GCM attachment format. Startup migrates referenced legacy bill photos with a per-file backup/restore sequence. The native weekly SMS worker has been changed to open the same SQLCipher database; the SQLCipher key is wrapped by a non-exportable Android Keystore AES-GCM key for native worker access.

These are source-code changes only until CI and on-device testing pass. The migration has not yet been device-tested. Do not enter real financial data or uninstall the app before testing recovery. Android Keystore invalidation, process-death during migration, database/worker contention, and restoration after app reinstall remain explicit test cases. A recovery passphrase is required on every app launch in this initial local authentication design; biometric convenience unlock is not yet implemented.
