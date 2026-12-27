# Finance App Security Audit — 2026-12-27

## Scope and limitations

This review is based on the repository's current feature branch, source files and the latest 100 reachable commits returned by GitHub. It is a source/configuration review, not a penetration test, device forensic examination, or proof that no secret has ever been exposed. GitHub's secret-scanning alert endpoint was not available through the connected repository interface. A full-history Gitleaks workflow is configured and has passed on the current implementation branch. This is evidence of the scan result, not proof that no secret was ever exposed.

The current product is a local-first Flutter/Android application. No HTTP API server, web admin panel, user account service, or multi-tenant backend is present in the inspected source tree. Server-route protection, server-side authentication, per-user API authorisation, and API rate limiting are consequently not applicable yet. They must be designed before a backend is introduced, not simulated inside the mobile client.

## Findings

| Priority | Finding | Evidence / impact | Required action |
|---|---|---|---|
| Critical / verification pending | SQLCipher database encryption is wired into the Store | The feature branch opens the production database with SQLCipher and contains a plaintext-to-encrypted export migration with integrity checks and rollback file handling. CI and Android device migration tests have not yet passed. | Complete CI, test migration with synthetic existing records, verify wrong-key rejection and recovery after process interruption. |
| High / verification pending | Bill-photo AES-GCM encryption is wired | Entry-form save/read paths use authenticated encryption and startup migration is implemented; device verification remains pending. | Test new and legacy attachments, tampering, file replacement and interrupted migration on Android. |
| High | Local passphrase startup lock implemented; identity authentication absent | App startup requires the recovery passphrase and verifies the key envelope. There is no biometric convenience unlock, session timeout or server identity because no backend exists. | Add tested session-lock behaviour and, if a backend is introduced, real identity authentication and server-side authorisation. |
| High / verification pending | Native SMS worker now opens SQLCipher database | Worker has been changed to use SQLCipher and an Android Keystore-wrapped DEK. Cross-process contention and queue correctness still need device tests. | Test simultaneous foreground writes and background queue capture; verify no plaintext database is created. |
| High | No tenant or user ownership model | No users/workspaces or owner_id columns are present. Current local-only single-profile model has no multi-user isolation. | Before adding cloud/multi-user features, add authenticated principal IDs and enforce ownership in every query and mutation at the data layer/server. |
| Medium | Input validation is incomplete across boundaries | Store validates core entries, dues and financial account records, but all SMS/native/database inputs and UI fields do not yet have a single central validation contract. | Centralise validation, enforce length/range/enum constraints and reject malformed native channel payloads. |
| Medium | Dependency lockfile is absent | pubspec.lock was not present in the inspected branch tree; CI resolves dependency versions at build time. | Commit pubspec.lock and review Dependabot updates; do not ship from floating dependency resolution. |
| Medium / scan passed | Full-history secret scan | Gitleaks scanned all reachable Git history and passed on the current branch. | Keep the workflow enabled; rotate any credential found by future scans and remove it from history where appropriate. |
| Not applicable yet | Admin routes and API rate limiting | No server routes or public API server exist in the current project. | Add route-level role checks, ownership checks, authentication middleware and per-IP/per-user rate limits when a backend is introduced. |

## Checklist status

1. API keys: no API integration or embedded service API key was identified in the reviewed application source. The current full-history Gitleaks workflow passed.
2. Admin routes: none found in the current mobile-only application.
3. Authentication: local recovery-passphrase unlock is implemented in source, with a local failed-attempt throttle after five failures; no server identity authentication, biometrics or session timeout.
4. User data isolation: no multi-user identity or tenant model exists yet.
5. Database protection: SQLCipher production open path and plaintext migration are implemented in source; CI and device verification are pending. Bill-photo encryption is wired but also unverified.
6. Rate limiting: local passphrase unlock throttling is implemented in source. No server API exists to rate-limit; backend request throttling remains not applicable until a backend exists.
7. Input validation: partial; strengthen native boundaries and every persistence entry point.
8. Git history: full-history Gitleaks passed on the current branch.
9. Dependency updates: Dependabot configuration added; lockfile and update review remain outstanding.
10. Full security audit: source review completed at this scope; dynamic penetration testing, Android device testing, dependency vulnerability triage and a successful secret-history scan remain outstanding.

## Release gate

Do not enter real financial data, enable cloud sync, or distribute a production build until:
- SQLCipher build and target-device migration/recovery tests pass.
- Bill photos and SMS pending data are confirmed protected at rest, including background-worker access.
- App unlock and key recovery are integrated and tested.
- Full-history secret scanning passes and any exposed secrets are rotated.
- A committed lockfile and dependency vulnerability review are available.
- Android release build and on-device security tests pass.

## Architecture rule for a future backend

When a backend is introduced:
- Authenticate every request using a maintained identity provider or well-reviewed authentication service.
- Derive user identity from the verified token, never from a client-supplied user_id.
- Enforce ownership in every database query and mutation; default-deny access.
- Require explicit role checks for administrative operations and keep admin routes separate.
- Apply rate limits by IP and authenticated principal, with stricter limits for login, recovery and export endpoints.
- Validate request schemas, lengths, ranges, enums and file uploads server-side.
- Keep secrets in server-side secret storage; never ship privileged API keys in the Android binary.


## 2026-12-27 implementation progress

The feature branch now contains the first integration of:
- Passphrase-gated local startup using the existing Argon2id/AES-GCM recovery envelope.
- SQLCipher as the production database open path, including an export-based migration path from the existing plaintext SQLite file and integrity checks.
- Android Keystore wrapping of the database key so the native WorkManager SMS worker can access the same encrypted database without storing the raw key in SharedPreferences.
- AES-GCM encryption and authenticated reads for bill-photo attachments, including startup conversion of referenced legacy attachments.
- Tests for encrypted attachment integration and recovery-envelope setup state.

These changes are **not yet security-verified**. CI must compile Dart and Kotlin and pass tests; then device testing must verify migration, wrong-passphrase rejection, attachment recovery, weekly SMS queue access, and recovery after app restart. The prior audit findings for encryption should be considered implementation-in-progress, not closed.


## Current branch implementation note — 2026-12-27

The app now has a passphrase-gated local startup and SQLCipher/attachment encryption wired in source. This is not a closed finding until current CI and target-device tests pass. The copied recovery envelope is not a backup: without an encrypted database backup, it cannot restore lost records by itself. Manual clipboard exports remain plaintext. No server routes, API rate limits, tenant ownership model or backend authentication exist because this repository currently builds a local Android application.


Local authentication throttling is a device-level control, not a substitute for server-side rate limiting. It is stored in Android secure storage and has unit tests for the lockout interval. CI and on-device verification remain pending.


## Encrypted backup implementation status — 2026-12-27

The feature branch now includes a password-protected backup package using Argon2id and AES-256-GCM, a 64 MiB payload limit for mobile memory safety, Android Storage Access Framework import/export, a consistent logical snapshot of every application table, bill-photo inclusion with SHA-256 validation, full-replacement restore with schema/table/column validation, transactional database rollback, fresh attachment identifiers, startup cleanup for interrupted attachment staging, and due-reminder rescheduling after successful restore.

Flutter static analysis and automated tests passed on the current branch, and the full-history Gitleaks scan passed. The APK workflow is still building. This is not a device verification or penetration test. Samsung A50 / Android 11 tests remain a release gate, especially export/import through the document picker, app-data-clear recovery, process interruption, low storage, attachment restoration, and reminder scheduling. Do not use real financial records until those device tests pass.
