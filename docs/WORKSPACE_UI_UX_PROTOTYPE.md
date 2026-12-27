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
