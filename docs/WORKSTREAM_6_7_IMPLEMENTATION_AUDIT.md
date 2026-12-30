# Workstream 6 and 7 — implementation audit and release gates

Audit date: 2026-12-30
Target branch: `chatgpt/email-integration-completion`

This document records the verified scope and implementation state. It is not a claim that both workstreams are production complete.

## Workstream 6 — Email ingestion (approved V1 scope)

### Approved V1 behaviour
- Android apps can share receipt email content to Finance App through `ACTION_SEND`.
- Accept only `text/plain` and `text/html`; HTML is converted to text for local review.
- Cold-start and warm-start shares are retained until Flutter acknowledges delivery.
- Shared content is bounded to 100 KB.
- The app routes content to a review screen; no transaction is saved until the user explicitly approves it.
- Duplicate recognition is part of the review flow.
- Sensitive credential/security content (including OTPs, passwords, verification codes, CVV/CVC and card/account credential patterns) is rejected.
- Manual copy/paste remains as a fallback.

### Explicitly out of scope for V1
- Gmail API, OAuth/PKCE, mailbox-wide access, provider tokens, background mailbox scans, automatic email-arrival ingestion and cloud AI extraction.
- A future provider connection requires a separate Product Owner scope and security decision. These deferred capabilities are not V1 completion blockers.

### V1 security constraints
- No Internet permission or direct network request is required for Share-to-Finance-App.
- No email content, attachments, credentials or access tokens may be written to logs.
- No email content is sent to cloud AI.
- User review and explicit approval remain mandatory before persistence.

### Remaining V1 validation
- Exact-head CI must pass, including Flutter analysis/tests, APK build, manifest audit and emulator smoke.
- Verify Android 11 share behaviour from a real email client, for both cold and warm app starts.
- Verify HTML/plain-text handling, size limit, sensitive-content rejection, duplicate detection and manual approval.
- Verify that dismissing review leaves the transaction ledger unchanged.

## Workstream 7 — Family Workspaces and multi-device sharing

### Existing implementation
- PR #20 is merged: pure Dart access-control domain rules.
- PR #22 is merged: experimental workspace schema migration proof of concept.
- PR #23 is merged: experimental workspace-scoped repository proof of concept.
- The current integration branch also contains workspace repository/schema POC code and tests.
- These are prototypes; they are not wired into the production Store or application screens.

### Production blockers
- The live `Store` still has global, unscoped data access methods.
- Existing `entries` do not have a financial-account relationship. The repository POC relies on a synthetic schema that adds `account_id`.
- The workspace migration POC is not wired into `Store.open()`; production migration and legacy-record ownership/backfill require explicit Product Owner approval.
- There is no trusted authenticated principal/session resolver. A caller-supplied member ID or digest is not identity proof.
- There is no production invitation transport, single-use secret lifecycle, recipient verification or acceptance UI.
- There is no independent workspace-key creation, key-envelope exchange, member key provisioning, revocation-triggered key rotation or recovery workflow.
- There is no encrypted shared-workspace synchronisation transport, change journal, cursor/checkpoint handling, conflict resolution or multi-device integration.
- Workspace scoping is not implemented across all data paths: dues, financial accounts, statement links, bill items, attachments, imports, SMS, dashboards, reminders, AI context, backup and restore.
- There is no production end-to-end isolation test matrix or physical-device test.

### Security design constraints
- Local device credential and a separate recovery passphrase remain the local unlock/recovery model.
- Shared access must not be derived from a local member ID, email address, UI state or caller-provided digest.
- Every financial row and attachment must be scoped to a workspace at the repository/database boundary.
- Workspace data and key envelopes must be encrypted; metadata must not expose financial contents or key material.
- Revocation must block future access and synchronisation and rotate the workspace key. It cannot erase information already decrypted or copied by a previously authorised member.
- Normal user-visible Google Drive encrypted files remain the backup location; this audit does not assume an appDataFolder design.
- Keep Family Workspaces disabled until every production blocker and release gate is satisfied.

## Required sequence

1. Finalise a trusted multi-device identity and session model.
2. Define the production workspace schema and legacy-record ownership/backfill semantics; obtain explicit Product Owner approval before any production migration.
3. Implement one production workspace-scoped repository and migrate every Store caller and every data path.
4. Implement verified invitations, recipient acceptance, workspace keys, encrypted key envelopes, recovery, revocation and key rotation.
5. Implement encrypted synchronisation, change journal, checkpoints and conflict handling.
6. Add cross-workspace isolation, authorisation, revocation, recovery and migration regression tests.
7. Validate on Android 11 and physical devices using synthetic data only.
8. Keep Family Workspaces disabled until all gates pass. Do not merge, migrate production data or publish a release without explicit Product Owner approval.

## Completion criteria

**Workstream 6 V1** is complete when the Share-to-Finance-App behaviour passes exact-head automated tests and Android 11 device QA, including privacy and manual-approval checks.

**Workstream 7** is not complete until production code is integrated across all data paths, trusted identity and key lifecycle are implemented, encrypted sync and recovery work, isolation/security tests pass on the exact commit, and device QA evidence is recorded. A green build or a schema/repository POC alone is insufficient.
