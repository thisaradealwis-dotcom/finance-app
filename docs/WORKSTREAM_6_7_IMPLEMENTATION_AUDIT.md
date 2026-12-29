# Workstream 6 and 7 — implementation audit and release gates

Audit date: 2026-12-29
Target branch: `chatgpt/email-integration-completion`

This document records the verified state of the repository before production integration. It is not a claim that either workstream is complete.

## Workstream 6 — Email ingestion

### Existing implementation
- PR #34 is merged.
- `lib/email.dart` parses only two hard-coded receipt formats: PickMe and iPay.
- `lib/screens/email_screen.dart` requires the user to copy and paste email content manually.
- Parsed receipts can be reviewed and manually added to the local transaction store.
- Existing tests cover sample PickMe/iPay parsing and several rejection cases.

### Missing for the requested feature
- No provider account connection or OAuth flow.
- No Gmail API client, read-only scope declaration, token lifecycle, secure token storage, disconnect/revoke flow, or provider configuration.
- No manual mailbox scan, scheduled scan, incremental history/checkpoint handling, pagination, or retry/backoff.
- No email metadata/source ledger, durable import idempotency across scans, or scan audit history.
- No general receipt/statement classification or supported provider/template registry.
- No robust MIME/body extraction for multipart HTML/plain-text messages or attachment handling.
- No user-selected scan window, sender/category filters, or explicit scan preview.
- No privacy filter pipeline that rejects OTP/security, password-reset, card credential and other prohibited content before persistence.
- No automated test suite for provider authentication, mailbox pagination, scan recovery, token revocation, or privacy filtering.

### Security and configuration gates
- Gmail is the only provider assumed for the first implementation; no other provider is inferred.
- Gmail API access must use the minimum read-only scope and an installed-app OAuth flow with PKCE. No client secret may be embedded in the app.
- A Google Cloud OAuth client must be configured for the actual Android application ID and signing certificate. This repository does not contain evidence of that configuration or a supplied client ID.
- Gmail restricted/sensitive-scope verification and distribution requirements must be checked before public release.
- The app must not scan on message arrival. Only a user action or a user-configured schedule may start a scan.
- Raw message bodies, attachments, access tokens, OTPs, passwords, card numbers and account credentials must not be written to logs or retained as transaction data.
- AI extraction remains on-device only. Provider APIs may retrieve messages, but no email content may be sent to cloud AI.

## Workstream 7 — Family Workspaces

### Existing implementation
- PR #20 is merged: pure Dart access-control domain rules.
- PR #22 is merged: experimental workspace schema migration proof of concept.
- PR #23 is merged: experimental workspace-scoped repository proof of concept.
- These are explicitly documented as prototypes and are not wired into the production Store or application screens.

### Production blockers
- The live `Store` still has global, unscoped data access methods.
- Existing `entries` do not have a financial-account relationship. The repository POC relies on a synthetic schema that adds `account_id`.
- The workspace migration POC assigns legacy records to a personal workspace, but is not wired into `Store.open()`; production migration requires explicit Product Owner approval.
- There is no trusted authenticated principal/session resolver. A caller-supplied member ID or digest cannot be treated as identity proof.
- There is no production invitation transport, single-use secret lifecycle, recipient verification, or acceptance UI.
- There is no independent workspace-key creation, key envelope exchange, member key provisioning, revocation-triggered key rotation, or recovery workflow.
- There is no encrypted shared-workspace synchronisation transport, change journal, cursor/checkpoint handling, conflict resolution, or multi-device integration.
- There is no workspace-aware implementation for all data paths: dues, financial accounts, statement links, bill items, attachments, imports, SMS, dashboards, reminders, AI context, backup and restore.
- There is no production end-to-end isolation test matrix or physical-device test.

### Security design constraints
- Local device biometrics/phone credential and a separate recovery passphrase remain the local unlock/recovery model.
- Shared access must not be derived from a local member ID, email address, UI state, or a caller-provided digest.
- Every financial row and attachment must be scoped to a workspace at the repository/database boundary.
- Workspace data and key envelopes must be encrypted; metadata must not expose financial contents or key material.
- Revocation must block future access and synchronisation and rotate the workspace key. It cannot erase information already decrypted or copied by a previously authorised member.
- Normal user-visible Google Drive encrypted files remain the backup location; this audit does not assume an appDataFolder design.

## Required sequence

1. Confirm the Google OAuth application configuration and supported provider scope.
2. Implement and test Gmail read-only connection, manual/scheduled scans, safe extraction, review, deduplication and disconnect.
3. Define the trusted multi-device identity and invitation/key exchange design.
4. Obtain Product Owner approval for the production workspace schema migration and legacy-record ownership/backfill semantics.
5. Implement a single workspace-scoped production repository and migrate every Store caller; keep shared workspaces disabled until the complete boundary is in place.
6. Implement encrypted synchronisation, invitations, key envelopes, revocation/key rotation and recovery.
7. Run automated regression/security tests, Android 11 compatibility tests and physical-device UAT.
8. Build a non-release QA APK from the approved integration branch. Do not merge, migrate production data, or publish a release without explicit Product Owner approval.

## Completion criteria

Neither workstream is complete until its production code is integrated, all relevant automated tests pass on the exact commit, the security gates above are satisfied, and Android QA evidence is recorded. A green build alone is insufficient.


## Integrated security and CI status — 30 Dec 2026

The Share-to-Finance branch is stacked on the SQLCipher/encrypted-recovery implementation. It retains the 100 KB input bound, text/plain and text/html only, cold/warm start handling, explicit review before saving, duplicate detection, and sensitive-content rejection. CI audits the merged APK for both SEND intent filters and confirms the application still has no INTERNET permission. Background SMS scanning remains disabled until encrypted staging is separately implemented.
