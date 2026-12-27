# Finance App Security Audit — 2026-12-27

## Scope and limitations

This review is based on the repository's current feature branch, source files and the latest 100 reachable commits returned by GitHub. It is a source/configuration review, not a penetration test, device forensic examination, or proof that no secret has ever been exposed. GitHub's secret-scanning alert endpoint was not available through the connected repository interface. A full-history Gitleaks workflow has therefore been added and must complete successfully before the history scan can be marked clean.

The current product is a local-first Flutter/Android application. No HTTP API server, web admin panel, user account service, or multi-tenant backend is present in the inspected source tree. Server-route protection, server-side authentication, per-user API authorisation, and API rate limiting are consequently not applicable yet. They must be designed before a backend is introduced, not simulated inside the mobile client.

## Findings

| Priority | Finding | Evidence / impact | Required action |
|---|---|---|---|
| Critical | Financial SQLite database is plaintext | Store opens the database through the standard sqflite package; SQLCipher dependency is present but is not the active database engine. Local database files can expose transaction, SMS-review and account records if app-private storage is extracted. | Integrate SQLCipher with a key obtained from the recovery envelope/device key vault; add safe migration, recovery and rollback tests. |
| High | Bill-photo attachments are plaintext | The AES-GCM attachment primitive exists, but the regular bill-photo save/read paths have not been wired to it. | Route all attachment writes and reads through the encrypted attachment store before enabling real-data use. |
| High | No app authentication / lock gate | Startup opens the local store and displays the app directly. There is no user identity, sign-in, biometric lock or session timeout. | Implement a local unlock gate backed by Android biometric/device credential and the recovery passphrase. Do not mistake a local lock for server user authentication. |
| High | Background SMS worker bypasses sqflite abstraction | Native worker opens finance.db directly using Android SQLite while Flutter uses sqflite. Concurrent access and plaintext queue handling need explicit validation. | Move queue writes behind a single coordinated database layer or use a documented cross-process locking strategy; test concurrent access. |
| High | No tenant or user ownership model | No users/workspaces or owner_id columns are present. Current local-only single-profile model has no multi-user isolation. | Before adding cloud/multi-user features, add authenticated principal IDs and enforce ownership in every query and mutation at the data layer/server. |
| Medium | Input validation is incomplete across boundaries | Store validates core entries, dues and financial account records, but all SMS/native/database inputs and UI fields do not yet have a single central validation contract. | Centralise validation, enforce length/range/enum constraints and reject malformed native channel payloads. |
| Medium | Dependency lockfile is absent | pubspec.lock was not present in the inspected branch tree; CI resolves dependency versions at build time. | Commit pubspec.lock and review Dependabot updates; do not ship from floating dependency resolution. |
| Medium | No automated secret-history scan | Existing .gitignore blocks common credential files, but ignore rules do not remove secrets already committed. | Run Gitleaks against full Git history; rotate any credential found and remove it from history where appropriate. |
| Not applicable yet | Admin routes and API rate limiting | No server routes or public API server exist in the current project. | Add route-level role checks, ownership checks, authentication middleware and per-IP/per-user rate limits when a backend is introduced. |

## Checklist status

1. API keys: no API integration or embedded service API key was identified in the reviewed application source. This is not a complete history guarantee; Gitleaks is being added.
2. Admin routes: none found in the current mobile-only application.
3. Authentication: not implemented.
4. User data isolation: no multi-user identity or tenant model exists yet.
5. Database protection: not complete; SQLite remains plaintext.
6. Rate limiting: no server API exists to rate-limit. Local UI throttling is not a substitute.
7. Input validation: partial; strengthen native boundaries and every persistence entry point.
8. Git history: automated full-history scan added; status remains pending until workflow succeeds.
9. Dependency updates: Dependabot configuration added; lockfile and update review remain outstanding.
10. Full security audit: source review completed at this scope; dynamic penetration testing, Android device testing, dependency vulnerability triage and a successful secret-history scan remain outstanding.

## Release gate

Do not enter real financial data, enable cloud sync, or distribute a production build until:
- SQLCipher is the active database engine and migration/recovery tests pass.
- Bill photos and SMS pending data are protected at rest.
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
