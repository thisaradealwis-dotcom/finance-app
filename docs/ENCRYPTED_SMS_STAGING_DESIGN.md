# Encrypted SMS Staging and SQLCipher Access Boundary

**Status:** Design proposal only — not implemented  
**Date:** 28 December 2026  
**Owner split:** Claude — Android SMS collection and scheduling; ChatGPT — database/key architecture, integration, QA and release-readiness assessment  
**Authority:** This document does not authorise Phase 2 implementation, a database migration, a PR merge or release.

## 1. Security objective

The Android SMS worker must never open, query, create or write the primary financial database. The primary database will be SQLCipher-protected and opened only by the authenticated foreground application through the single Dart Store boundary.

The worker must not be given the SQLCipher database key or any unrestricted database handle. It may collect only during a user-requested scan or a user-configured scheduled scan. It must not read messages immediately on arrival.

## 2. Required architecture

Separate the data path into three trust zones:

1. **Android SMS provider:** The worker reads permitted message records in memory only during an approved scan.
2. **Encrypted staging inbox:** The worker writes small, individually encrypted candidate-evidence envelopes to app-private, non-backed-up files. It has no SQL database connection.
3. **Authenticated foreground importer:** After the user passes LockGate and the app unlocks its data key, the foreground application decrypts and validates staged candidates and imports them through the single SQLCipher-backed Store API.

No raw SMS body, OTP, password, full card/account number or authentication content is persisted at any stage. Exclusion and redaction occur before staging. Logs contain counts and safe error codes only.

## 3. Key hierarchy and cryptographic envelope

### 3.1 Primary financial database

- Generate a random 256-bit database data-encryption key (DEK).
- SQLCipher uses that DEK; it is not derived directly from the user's passphrase.
- Android Keystore protects a device-specific wrapping key for the DEK.
- The foreground app obtains the DEK only after successful app authentication.
- The worker never receives the database DEK, the device wrapping key, a SQLCipher passphrase or a database handle.
- The primary database is opened only through the encrypted Store implementation. Ordinary Android SQLiteDatabase access to finance.db is prohibited.

### 3.2 Worker-to-foreground staging envelope

**Preferred design for proof-of-concept:** hybrid public-key encryption so the worker can encrypt evidence but does not have a decryption operation.

1. During authenticated foreground setup, generate an Android Keystore asymmetric key pair for the staging inbox. Use a RSA key size and OAEP parameters supported by the minimum Android version; the initial candidate is RSA-3072 with OAEP-SHA-256. Verify provider compatibility on the actual supported API/device matrix before approval.
2. Keep the private key non-exportable and require user authentication for private-key decryption. Export only the public key to the worker's narrowly scoped staging component.
3. For each candidate, generate a fresh random 256-bit AES key and 96-bit nonce.
4. Encrypt the minimal candidate-evidence payload with AES-256-GCM. Bind the envelope version, candidate ID, source type, event timestamp and parser version as authenticated associated data.
5. Wrap the one-time AES key using the staging public key and RSA-OAEP-SHA-256.
6. Write the envelope atomically to an app-private noBackupFilesDir staging directory. Use an opaque filename; do not put sender, payee, amount or message text in the filename.
7. Only the authenticated foreground importer can invoke the private-key unwrap/decrypt operation. The worker module must not contain or call private-key decryption code.

The exact cryptographic provider, OAEP MGF1 digest configuration, key authentication policy and minimum Android API support are proof-of-concept gates, not assumed facts. If this asymmetric design is not compatible with the supported devices, stop and review an alternative; do not fall back to storing plaintext or giving the worker the primary database key.

## 4. Worker responsibilities and restrictions

The worker may:
- Run only from explicit manual or user-scheduled scan requests.
- Read the Android SMS provider under granted permission.
- Apply security-message/OTP exclusion before persistence.
- Run the approved local parser/classifier in memory.
- Normalise candidate evidence into the shared versioned evidence contract.
- Create an encrypted envelope using the public staging key.
- Write the encrypted envelope atomically and return safe aggregate status.

The worker must not:
- Open finance.db, any SQLCipher database or any SQLite database containing financial records.
- Import or call android.database.sqlite.SQLiteDatabase.
- Use the SQLCipher DEK, database wrapping key or staging private key.
- Persist raw message bodies or unredacted sender/message content.
- Write directly to the financial ledger or confirm an obligation.
- Trigger scans from SMS arrival broadcasts.
- Log message text, account/card numbers, OTPs, credentials, financial amounts or encrypted key material.

The former WeeklySmsWorker.kt implementation directly accessed finance.db through ordinary SQLiteDatabase and persisted masked SMS content. That implementation has been replaced on the SQLCipher integration branch with a no-op security stub. MainActivity now cancels legacy periodic/manual SMS jobs and refuses to enqueue new background jobs. Foreground, user-initiated SMS reads remain available. This is a containment measure, not implementation of encrypted staging.

## 5. Foreground import protocol

1. The app completes startup authentication and opens the primary SQLCipher store through the approved key-unwrapping path.
2. The foreground importer enumerates staged envelope files and validates the envelope version and size limits.
3. The app authenticates to the staging private key and decrypts each candidate.
4. It validates source provenance, timestamps, amount/currency, confidence, parser version and required fields.
5. It derives or validates a stable candidate ID/fingerprint and imports idempotently in a SQLCipher transaction.
6. Imported evidence remains a candidate requiring user confirmation where the shared contract says confirmation is needed. It is not silently converted into a ledger entry or debt.
7. The staging file is deleted only after the SQLCipher transaction commits and the imported candidate can be read back successfully.
8. If the app crashes before commit, the envelope remains and can be retried. Duplicate IDs/fingerprints prevent duplicate imports.

## 6. Data and file lifecycle

- Staging directory: app-private internal storage under noBackupFilesDir; never shared storage, Drive or Android Auto Backup.
- One envelope per candidate; fresh AES key and nonce for every envelope.
- Atomic write: temporary file, flush/sync, rename to final opaque filename.
- Enforce maximum file size, candidate count and retention age.
- On successful import, remove the envelope.
- On invalid tag, unknown format, invalid key or failed validation, quarantine or discard only under a documented retention policy; do not import partial data.
- Do not silently delete unreadable staging data. Surface a safe recovery/rescan message.
- Do not persist full message content to recover parser failures. The user may initiate a fresh scan if the original message remains available.

## 7. Shared interface and ownership

- **Claude:** SMS provider access, manual/scheduled WorkManager execution, pre-persistence exclusion, local parsing, candidate creation and encrypted envelope production using the public-key-only interface.
- **ChatGPT:** SQLCipher primary store, DEK/key hierarchy, foreground private-key decryption boundary, candidate import transaction, schema/integrity contract and integration review.
- **ChatGPT QA responsibility:** define and execute independent tests for worker restrictions, encryption envelopes, locked-device behaviour, duplicate/retry handling and end-to-end import, coordinating with Claude on Android implementation evidence.
- **Backup owner remains Claude** under the current approved responsibility agreement. Backup must include the approved primary data and relevant metadata; transient staging files should not be backed up as user records. Backup key envelopes and restore of any durable scan checkpoints must be coordinated with ChatGPT.

## 8. Required proof-of-concept and acceptance tests (future implementation gate)

No production database migration may begin until all of the following are demonstrated in a disposable test application/database:

### Cryptography
- Public-key encryption succeeds without private-key access.
- Worker-facing code cannot invoke private-key decrypt or unwrap.
- Private-key decrypt fails before user authentication and succeeds after the intended authentication flow.
- Tampered ciphertext, AAD, nonce, wrapped key or envelope metadata is rejected.
- Unique nonce/key generation is tested; no key/nonce reuse.
- Key invalidation, biometric/device credential changes and recovery/rescan behaviour are documented.

### Database boundary
- Static CI guard rejects SQLiteDatabase imports or direct finance.db access in worker code.
- Worker tests run with the primary database unavailable and still produce encrypted staged evidence.
- Worker cannot read or write the primary SQLCipher file.
- Foreground importer is the only path from staged evidence to the financial store.
- SQLCipher wrong-key rejection and encrypted-file inspection pass.

### Lifecycle and reliability
- Manual scan and user-scheduled scan work; SMS-arrival-triggered scanning is absent.
- Device locked after first unlock, reboot-before-first-unlock, app force-stop and WorkManager retry states are tested.
- Crash before/after file rename, before DB transaction, after DB commit and before file deletion are tested.
- Duplicate scan and retry produce one candidate.
- No raw SMS body or excluded security content appears in files, database rows, logs, crash reports or backups.
- Restore and device migration preserve required checkpoints without restoring transient plaintext or stale staging envelopes.

## 9. Threat-model limits and open decisions

- Android components in one application normally share an app UID. Keystore user-authentication requirements and code-level module boundaries reduce worker access, but are not a process-isolation boundary against a compromised application process.
- A compromised/rooted device or malicious code executing with the app's UID may still attack in-memory data or invoke permitted platform APIs. The design protects stored data and narrows normal code paths; it does not claim protection against every fully compromised device.
- Decide the minimum Android API, Keystore hardware-backed requirement, RSA-OAEP provider configuration, auth validity policy, staging retention, and recovery/rescan behaviour during the disposable proof-of-concept.
- If private-key authentication makes unattended scheduled scans impossible on a supported device, retain encrypted staging and defer decryption until the user unlocks the app. Do not weaken the primary database boundary to make background processing easier.

## 10. Current implementation status and scope

**Containment implemented on `chatgpt/encryption-mainline-integration`:** the legacy background worker is a no-op, MainActivity cancels legacy SMS jobs and does not enqueue new ones, and the foreground user-initiated SMS reader remains available. CI must statically verify that the worker has no SQLite, SMS-provider, file-write or key access.

**Not implemented:** encrypted staging inbox, asymmetric staging key pair, envelope encryption, authenticated foreground importer, crash-safe file lifecycle and end-to-end staging tests. These remain a separate Phase 2 implementation requiring explicit Product Owner approval and the assigned Android worker implementation owner. No claim is made that background SMS scanning is operational.

This containment change does not alter the database schema, migrate data, merge a PR, generate production keys or authorise a release.
