# Workspace UI/UX prototype

This document describes the first visible product structure for local-first
personal and family workspaces. It is a presentation prototype, not a working
sharing or cloud implementation.

## Product principles

- Personal workspace is the default and remains private.
- Family workspace is a separate data boundary; nothing is shared by default.
- A user's own Google account is used for their Drive connection.
- Drive stores encrypted blobs only; workspace keys are held by authorised
  devices and are never uploaded as plaintext.
- The app remains usable offline. Sync is eventual, not guaranteed real-time.
- No screen should imply that an invitation, upload, sync or restore succeeded
  until the corresponding implementation returns a verified success.
- No central company server is required to store readable financial data.

## Navigation and screen map

More -> Workspace & sharing

Workspace & sharing screen:
1. Workspace cards: Personal (current) and Family (planned).
2. Overview tab: local data status, family sync status, Drive backup status,
   and planned permissions.
3. Members tab: owner, invite preview and planned member permissions.
4. Devices tab: current phone, add-device preview and key-management status.
5. Implementation status: data model, membership, sync, backup stages.

All future actions are clearly labelled as preview/planned and currently show
a non-mutating explanation. The screen must not create a real invite, upload
data, alter permissions or change the active ledger.

## User journeys to implement after the prototype

### Create a family workspace
Personal workspace -> Create family workspace -> Name workspace -> Review
privacy and key recovery -> Create locally -> Owner becomes first member.
Creation must not move personal transactions into the family workspace.

### Invite a member
Family workspace -> Invite member -> choose permissions -> display QR invite
with short-lived challenge -> invitee verifies fingerprint -> owner confirms
member and device -> Drive folder is shared to invitee's own Google account ->
workspace key is wrapped for that device -> member joins.

### Sync
Save locally -> append immutable workspace change -> encrypt before upload ->
upload to selected shared Drive folder -> other authorised device downloads ->
verify membership, signature, workspace ID, key version and authentication tag ->
deduplicate -> apply locally. Conflicts in amount/date/account/payment data
must be shown to the user, not silently overwritten.

### Automatic backup and restore
Encrypt local snapshot on device -> upload versioned immutable backup to the
user-selected Drive folder -> retain multiple generations -> verify hash.
Restore downloads to staging, authenticates and validates, shows preview,
requires explicit confirmation, then atomically replaces the chosen local
workspace. Never overwrite current data before validation succeeds.

## UI states required before production

- Local only / not connected / syncing / up to date / delayed / offline /
  permission revoked / storage full / conflict / backup failed / restore ready.
- Owner / member / read-only / custom permissions.
- Pending invitation / accepted / expired / revoked.
- Current device / linked device / revoked device.
- Recovery key available / recovery required / key rotation pending.

## Accessibility and usability

- All status states use text, not colour alone.
- Buttons have explicit verbs and do not imply unsupported functionality.
- Keep destructive actions behind confirmation.
- Explain that revoked members may retain previously downloaded data.
- Do not show personal transaction details in family setup previews.
- Support narrow Android screens, large text and screen readers.

## Scope boundary

This first UI prototype does not implement workspace persistence, SQL schema
migration, identity, cryptographic key exchange, Google OAuth, Drive APIs,
background sync, conflict resolution or cloud backup. Those must be implemented
and tested separately before enabling these controls.

## Developer implementation board

This board is the agreed delivery order. UI labels must reflect actual code status,
not intended future capability.

| Stage | Scope | Current status | Exit evidence |
|---|---|---|---|
| 0 | Existing local finance features and encrypted local database | Existing implementation; regression validation required | Full tests and offline device checks |
| 1 | Workspace schema, workspace-scoped repositories, role enforcement | Next implementation stage | Migration tests and cross-workspace isolation tests |
| 2 | Device identity, workspace keys, invitations and membership lifecycle | Not started | Two-device key exchange tests and threat review |
| 3 | Append-only encrypted Drive sync and offline queue | Not started | Two-account OAuth tests and tamper/replay tests |
| 4 | Conflict history, deterministic merge and member key rotation | Not started | Offline concurrent-edit and revocation tests |
| 5 | Versioned encrypted Drive backup and restore | Local file backup exists; Drive automation not started | Fresh-install restore test and retention verification |
| 6 | AI hand-off and optional BYOK | Not started | PII minimisation, consent and response validation tests |

## Workspace access model

Roles are scoped to a single workspace:
- OWNER: full control, including member administration and workspace lifecycle.
- ADMIN: manage members and workspace settings, but cannot transfer or delete the owner.
- MEMBER: read and write permitted shared records.
- READ_ONLY: view permitted shared records without mutation.

Account visibility is an additional per-account restriction, not a replacement
for the workspace role. A record must pass both workspace membership and
account-visibility checks before it can be read or changed.

## Required record metadata

The target synchronised record envelope carries workspace_id, record_id (UUID
v4), device_id, updated_at (UTC), lamport_clock, is_deleted and created_by.
Existing tables do not yet uniformly satisfy this target. Migration must be
incremental, preserve existing records, assign a private personal workspace
without moving data into family space, and provide rollback/recovery tests.
Do not claim full compliance until every synchronised table and repository
query/write is workspace-scoped.

## Storage and cryptography decisions

- Personal backup may use a user's private Drive appDataFolder or a user-selected
  folder. appDataFolder is not shared with other accounts.
- Family sync requires a standard shared Drive folder and explicit access for
  each invited Google account.
- Drive stores encrypted immutable objects; it is not a transactional database
  or a distributed lock manager.
- Delta object names must be unique and collision-resistant. File content must
  be authenticated and bind workspace, device, sequence/clock and key version.
- LWW tie-breaking is deterministic, but losing financial edits must be kept
  in conflict/audit history and surfaced for review.
- Revocation and key rotation prevent a removed member from decrypting future
  key-version data; they cannot erase data or keys already downloaded.
- Hardware-backed private-key protection must be capability-checked; do not
  assume every Android device supports the same secure hardware.

## UI truthfulness requirements

The workspace screen is a non-mutating prototype until its service layer exists.
No button may claim to create a workspace, send an invitation, sync, back up,
restore or revoke access before the operation returns verified success.
Keep visible states for offline, pending, syncing, delayed, conflict, revoked,
backup failure, restore preview and key-rotation pending.

## Acceptance test gates

Do not enable family sync or automatic Drive backup until:
1. Offline create/edit/read works without crashes.
2. Two-device concurrent edits converge without silent loss.
3. A revoked member cannot decrypt newly rotated-key deltas.
4. Drive objects reveal no readable financial values or merchant details.
5. Restore succeeds on a clean installation after authentication and preview.
6. Secret scanning and log tests find no API keys, recovery phrases or tokens.
7. Google Drive OAuth and folder permissions are tested using two separate
   real Google accounts.
