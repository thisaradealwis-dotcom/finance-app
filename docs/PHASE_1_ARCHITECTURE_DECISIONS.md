# Phase 1 — Repository Audit and Architecture Decisions

> **Superseded architecture note (1 January 2027):** The Product Owner's approved `FINANCE APP_5.pdf` is the controlling requirement. This earlier Drive-sync proposal is no longer current. The application must remain local-only: no Google Drive authorisation, cloud storage/sync, backend, hosted API or external AI. Family sharing is planned as controlled Bluetooth device-to-device transfer. Backups must be encrypted before export.

**Status:** Phase 1 design and planning complete  
**Baseline audited:** `main` at `48d5fae1da52c3c595d6561eb1074368e5780fbb`  
**Date:** 28 December 2026  
**Scope:** Assessment and architecture only. This document does not authorise a code migration, PR merge, destructive operation or release.

## 1. Phase 1 exit criteria

| Deliverable | Result |
|---|---|
| Repository structure and technology inventory | Complete |
| Current implementation and security gap audit | Complete |
| Open PR, dependency and ownership inventory | Complete |
| Target architecture and trust boundaries | Complete |
| Shared Claude/ChatGPT interface boundaries | Defined; partner confirmation pending |
| Technology candidates and validation gates | Documented |
| Risk register and implementation sequence | Complete |
| Phase 2 entry criteria | Defined |

Phase 1 is complete as a design/planning phase. Proof-of-concept builds, package compatibility tests, migration tests and application code changes are Phase 2 work. They are not represented as completed here.

## 2. Audited baseline

- Flutter/Dart Android application.
- CI currently uses Flutter 3.50.4 and Java 21.
- `pubspec.yaml` declares Dart SDK `^3.5.0`.
- Main branch uses `sqflite` and schema version 11.
- Main branch contains a raw Android SQLite SMS worker.
- Tests use `sqflite_common_ffi`; those tests currently exercise ordinary SQLite, not SQLCipher.
- The CI workflow generates the Android project and manifest during the build; Android platform files are not all tracked as normal source files.
- CI performs Dart analysis, Flutter tests, APK build, upgrade smoke tests and emulator launch.
- The repository README is currently insufficient as developer and product documentation.

## 3. Verified high-priority gaps

1. **Plaintext primary database:** `Store.open()` opens `finance.db` through ordinary `sqflite`.
2. **Startup lock bypass:** `FinanceBootstrap` returns `FinanceApp` directly when the store opens successfully. `LockGate` is applied only to the error/loading MaterialApp branch. The normal successful startup path is not gated.
3. **Plaintext backup:** `Backup.encode()` serialises financial data as JSON format 1.
4. **Second database access path:** `WeeklySmsWorker.kt` opens `finance.db` using Android `SQLiteDatabase` directly and creates/writes `sms_pending`. It would bypass a Flutter-only SQLCipher conversion.
5. **Sensitive staging data:** SMS sender/body-derived data is stored in the pending queue. Masking is not a substitute for encryption.
6. **Incomplete backup coverage:** current backup model explicitly omits bill photos. Settings, scan state/checkpoints and future workspace metadata are not demonstrated as included.
7. **Weak scan cursor:** the worker scans a rolling ten-day window; this is not the required durable per-source checkpoint design.
8. **Authentication/key gap:** device credential prompt exists, but no app data-key hierarchy, recovery passphrase envelope or Keystore-wrapped database key is implemented.
9. **No email ingestion or family sharing:** these capabilities are not present in the audited main-branch implementation.
10. **Tests do not prove encrypted storage:** the current FFI database tests do not establish SQLCipher encryption, wrong-key failure, key recovery or encrypted migration behaviour.

## 4. Target architecture

### 4.1 Data and storage boundary

- One versioned storage contract owns schema, migrations, transactions, integrity checks, data retention, export and restore.
- Financial data is stored in SQLCipher, not plaintext SQLite.
- No component may create or open a parallel plaintext financial database.
- Android workers must not use Android's ordinary `SQLiteDatabase` against the financial store.
- Preserve existing record IDs, integer-cent money values and schema semantics where possible.
- Treat pending imported evidence as sensitive data and encrypt it at rest.
- Keep user-confirmed ledger records distinct from imported candidates and unconfirmed inferences.

### 4.2 Encryption and key hierarchy

- Generate a random 256-bit data-encryption key (DEK); do not use a human passphrase directly as the SQLCipher key.
- Android Keystore protects a device-specific wrapping key for normal foreground unlock.
- App access requires Android biometric/device credential according to the selected authentication policy.
- A separate recovery passphrase derives a recovery wrapping key using a vetted password KDF. Argon2id is the preferred candidate, subject to Android implementation availability and performance testing.
- The recovery envelope wraps the same random DEK; it does not create a second database identity.
- Persist only encrypted key envelopes, salts, KDF parameters and non-secret metadata.
- Never log, export or commit passphrases, plaintext DEKs, Keystore material or credentials.
- Wrong-key, failed authentication, invalid envelope, failed integrity check and failed migration must fail closed. Never silently replace an unreadable database with an empty one.

### 4.3 Authentication and app lifecycle

- Authentication and key-unwrapping must happen before the normal app shell or database is made available.
- Apply lock enforcement to the successful startup path, resume lifecycle, app-switcher previews and sensitive screens.
- Do not confuse Android device screen lock with encryption: the device lock is an authentication factor, while the DEK and encrypted database protect stored records.
- Recovery must be a deliberate, tested flow. Do not silently reset keys after biometric/device credential changes.

### 4.4 Background SMS processing

A more detailed, design-only worker boundary and encrypted staging proposal is maintained in [`docs/ENCRYPTED_SMS_STAGING_DESIGN.md`](ENCRYPTED_SMS_STAGING_DESIGN.md). It is not implemented and does not authorise Phase 2.

- Retain explicit user-triggered and user-scheduled scans only. No SMS-arrival-triggered reading.
- Do not give a background worker unrestricted access to the primary financial database.
- Preferred boundary: a narrowly scoped encrypted ingestion staging queue with its own restricted key and schema; the worker may append candidate evidence only. The foreground app, after authentication, validates and imports evidence into the primary encrypted store through the shared transaction contract.
- If implementation instead requires worker access to the primary SQLCipher database, this must be justified and threat-modelled before approval; ordinary SQLite access is prohibited.
- Store per-source checkpoints and overlap windows, separate historical scan state from incremental state, use stable source fingerprints, idempotent writes and retry-safe transactions.
- OTPs, credentials and security messages must be excluded before persistence. Masking is an additional minimisation control, not the security boundary.

### 4.5 Backup and restore

- Replace JSON backup with a versioned authenticated-encryption package.
- Keep records and attachments on-device. No application-managed cloud export or sync.
- Do not request Google Drive account access or implement Drive appDataFolder integration.
- The recovery passphrase protects a backup key envelope; authenticate the complete package before parsing records.
- Manifest and coverage must include, where applicable: ledger entries, dues, financial accounts, statement links, bill-item details, bill photos, user settings, source approvals, scan checkpoints and workspace metadata.
- Restore to temporary storage; verify authentication, integrity, schema and attachment hashes; show a conflict preview; commit transactionally only after confirmation.
- Failed restore must leave existing local records unchanged.

### 4.6 Family workspaces and multi-device sharing

- Personal and shared workspaces have independent random workspace keys.
- Each enrolled device has an identity/keypair and explicit verified enrolment.
- Invitations require explicit acceptance. Roles: OWNER, ADMIN, MEMBER and READ_ONLY, with account-level visibility controls.
- No Drive sync is permitted. Encrypt backups on-device before any user-initiated export.
- Use versioned change records, idempotent delta sync, conflict review, audit events, revocation and workspace-key rotation.
- Explain the revocation limitation: revocation blocks future access but cannot erase information already decrypted or copied by a formerly authorised device.

### 4.7 Shared transaction/evidence contract

Claude owns collection, parsing and evidence quality. ChatGPT owns database/security boundaries and cross-workstream integration.

The versioned candidate-evidence contract should contain:
- Stable candidate ID and source type.
- Source reference/fingerprint and source event timestamp.
- Capture/import timestamp.
- Amount in integer cents and ISO currency code.
- Direction and candidate transaction type.
- Candidate category and merchant/payee.
- Confidence score and confidence explanation.
- Provenance and parser/model version.
- Processing and user-confirmation state.
- Duplicate/reconciliation references.

Imported candidates must not become confirmed ledger entries or obligations merely because a model inferred a likely purpose or recurrence. User corrections must be explicit, attributable and testable.

## 5. Technology decisions and validation status

| Concern | Candidate / direction | Status |
|---|---|---|
| Encrypted Flutter SQLite | `sqflite_sqlcipher 3.4.1` | Candidate only; validate package/toolchain, Android release build, schema migration, wrong-key behaviour and FFI test strategy in Phase 2 |
| SQLCipher format | SQLCipher 4.x | Candidate; confirm exact bundled native version and migration behaviour |
| Device key wrapping | Android Keystore AES-GCM wrapping key | Design direction; validate auth policy, invalidation and Android API/device behaviour |
| Recovery KDF | Argon2id | Preferred; select maintained compatible implementation and benchmark on supported devices |
| Backup AEAD | AES-256-GCM or another reviewed AEAD construction | Format decision required before implementation; use vetted library, unique nonce and authenticated manifest |
| Background ingestion | Restricted encrypted staging queue | Preferred design; Claude/ChatGPT interface agreement required |
| File import/export | Android Storage Access Framework / user-selected file provider | Manual user action only; encrypted backups required before export |
| Workspace sync | Encrypted versioned change records | Design direction; detailed protocol required before feature implementation |

### SQLCipher package compatibility notes

The current CI uses Flutter 3.50.4, while the package listing for `sqflite_sqlcipher 3.4.1` states a Flutter minimum of 3.35 and Dart minimum of 3.9. The project's Dart constraint `^3.5.0` permits newer Dart 3.x versions, so the published constraints appear compatible with the CI toolchain. This is not a successful build test.

The package is a fork rather than the primary sqflite publisher's official encrypted build. It requires release-build ProGuard keep rules for `net.sqlcipher.**`. The package's native SQLCipher version and wrong-key/migration behaviour must be tested against the project's existing database and Android release configuration.

The current `sqflite_common_ffi` test setup does not automatically become SQLCipher-aware by replacing the production import. Phase 2 must deliberately establish a test strategy that exercises real SQLCipher behaviour, including Android instrumentation/release tests. Do not treat ordinary FFI SQLite tests as encryption evidence.

## 6. PR and ownership reconciliation

The live task/PR register is maintained in [`docs/PROJECT_TASK_REGISTER.md`](PROJECT_TASK_REGISTER.md). It records accountable owners, branches, dependencies, current evidence, blockers and next actions; refresh it whenever material status changes.

The current approved responsibility agreement is documented in PR #14 and is not merged into main. Main's `AGENTS.md` still has older stage/folder rules; the approved agreement must be treated as the intended ownership baseline, while PR #14 remains subject to Product Owner review and merge approval.

Existing PR ownership is retained:
- PR #6 — ChatGPT: debt payoff.
- PR #12 — ChatGPT: Sri Lankan tax reporting.
- PR #7 — Claude: bill intelligence.
- PR #11 — Claude: data accuracy.
- PR #10 — shared integration; draft and dependent on its existing feature branch chain.
- PRs #5, #8 and #9 are already merged; do not recreate their changes.
- PR #14 is documentation/ownership governance; open and unmerged.

No ownership transfer or merge is authorised by this Phase 1 document.

## 7. Risk register

| ID | Risk | Severity | Required control / owner |
|---|---|---|---|
| R1 | Plaintext database remains readable if app files are extracted | Critical | SQLCipher migration, ChatGPT |
| R2 | Normal startup bypasses lock gate | Critical | Fix bootstrap/auth gate before opening store, ChatGPT |
| R3 | Native worker bypasses encrypted storage | Critical | Restricted encrypted staging contract, joint; Claude ingestion |
| R4 | Plaintext JSON backup exposes all records | Critical | Authenticated encrypted backup package, Claude with ChatGPT key interface |
| R5 | Existing user data lost during encryption migration | Critical | Atomic copy/verify/swap, rollback and backup-restore tests, ChatGPT |
| R6 | Background worker cannot use an auth-bound key after reboot/while locked | High | Restricted staging key design and device-state tests, joint |
| R7 | SMS/statement evidence contains authentication secrets | Critical | Pre-persistence exclusion, allowlisted extraction, redacted logs, Claude |
| R8 | Backup omits attachments/settings/checkpoints | High | Explicit manifest and coverage tests, Claude |
| R9 | Local device-to-device transfer conflicts expose or overwrite data | High | Bluetooth transfer, ownership checks, approval and conflict review |
| R10 | Tests use plaintext SQLite while production uses SQLCipher | High | Cipher-aware integration and Android tests, ChatGPT |
| R11 | Old stage ownership rules conflict with approved allocation | Medium | Review PR #14; no silent reassignment, ChatGPT |
| R12 | Inferred recurring payment becomes a confirmed debt/bill | High | Candidate/confirmed state separation and confidence gates, Claude |

## 8. Implementation sequence and Phase 2 entry gate

Phase 2 should begin with a narrow, non-destructive proof-of-concept before the production database is touched:

1. Pin the SQLCipher package and native library versions; record licences and build configuration.
2. Build a disposable test app/database using the current CI Flutter/Java toolchain.
3. Prove database creation, reopen with correct key, rejection with wrong key, encrypted file inspection, transaction rollback, close/reopen and Android release minification.
4. Prove Android Keystore key generation, wrapping/unwrapping, authentication requirements, reboot behaviour and key invalidation handling on representative Android devices.
5. Agree the restricted SMS staging queue contract with Claude; test it while the primary app database remains locked.
6. Design a migration harness that copies schema v11 into a new encrypted database, verifies row counts and record-level hashes, verifies attachments, and only then permits an atomic cutover. Preserve the original until explicit successful verification and user-approved migration.
7. Define backup envelope and coverage before any migration can make existing backups obsolete.
8. Obtain independent review of the design and test evidence before the first production data migration.

### Phase 2 must not start production migration until all of these are true

- SQLCipher proof-of-concept passes CI and Android release testing.
- Keystore and recovery key-envelope design has been reviewed and tested.
- Background worker cannot write to plaintext financial storage.
- Migration rollback and data-integrity evidence exists.
- Backup/restore compatibility and user recovery path are defined.
- Claude confirms the ingestion/staging contract or raises concrete blocking issues.
- Product Owner approves the implementation plan and migration risk.

## 9. Phase 1 completion statement

Phase 1 is complete at the repository-audit, architecture, ownership-reconciliation, risk-register and implementation-planning level.

It does **not** claim that the app is secure, that SQLCipher is integrated, that data has been migrated, that the backup system is encrypted, or that family sharing works. Those are implementation and verification outcomes for later phases.

No application code, database, user financial data, PR ownership, merge state or release was changed by Phase 1.
