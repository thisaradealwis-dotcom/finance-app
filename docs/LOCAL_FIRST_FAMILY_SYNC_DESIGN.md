# Local-first family workspaces, encrypted sync and Drive backup

Status: implementation plan and security contract. The local SQLCipher database,
device key vault, encrypted attachment format and encrypted backup container
exist in the development branch. Family workspaces, multi-device sync and
Google Drive integration are not yet implemented.

## Product invariants

1. The phone is the primary runtime and the local encrypted database is the
   source of truth for that installation.
2. The app must remain useful offline. No company-operated financial-data
   server is required for normal use, local calculations, transaction entry,
   backup encryption or restore decryption.
3. Personal workspaces are private by default. Joining a family workspace does
   not expose a member's personal workspace.
4. A workspace is the security boundary. Every shared record, attachment,
   change batch and workspace setting must carry a workspace ID and be
   authorised against the active membership before it is applied.
5. Google Drive stores encrypted blobs only. Drive permissions control who can
   fetch files; cryptographic membership controls who can decrypt them.
6. AI, if added later, is optional and is not part of sync or backup.
7. No automatic merge may silently overwrite conflicting financial values.

## Important Google Drive distinction

The Drive appDataFolder is private to one Google account and is not a shared
family folder. Family synchronisation must use a user-visible Drive folder
shared with the invited Google accounts, or a future user-selected provider
with equivalent sharing semantics. Each member authenticates to their own
Google account. The app must not ask users to share Google passwords.

The shared folder contains opaque, versioned encrypted objects and manifests.
It must not contain plaintext database files, readable transaction JSON,
unencrypted attachments, recovery passphrases, raw workspace keys or device
private keys. OAuth tokens remain in platform secure storage. Use the narrowest
Drive scope that supports the selected-folder and sharing workflow; verify the
actual consent screen and API behaviour before release.

Drive is a storage and change-discovery transport, not a database, lock manager,
or guaranteed real-time messaging service. Android background execution can
be delayed. Sync is eventual: upload/download when the app is active, connectivity
is available, or scheduled background work is permitted.

## Workspace and identity model

- A local installation has a random installation ID and a device key pair.
- A workspace has a random immutable ID, a type (personal or family), a
  display name, an owner device/member ID, a key version, and creation time.
- Each member has a stable member ID, a public-key fingerprint, role, explicit
  permissions, membership status and joined/revoked timestamps.
- Each device has a stable device ID, member ID, public encryption key,
  public signing key, last-seen time and revocation status.
- Roles are convenience presets, not a substitute for per-operation
  authorisation. The owner can manage membership; members receive only the
  permissions explicitly granted.
- Never trust role or permission values received from an unverified sync
  object. Membership changes must be authenticated by an existing owner/admin
  signing key and checked against the workspace key version.

## Privacy and key model

- Keep the local SQLCipher DEK unique to each installation.
- Generate a separate random 256-bit key for each workspace. Do not reuse the
  local database DEK, backup passphrase key, or another workspace's key.
- Encrypt every sync change batch using AES-256-GCM with a fresh 96-bit nonce.
  Bind workspace ID, change ID, sequence, creation time and format version as
  authenticated associated data.
- Use authenticated public-key key agreement to wrap the workspace key to each
  invited device. Verify public-key fingerprints through an explicit
  QR/out-of-band confirmation step to prevent silently accepting a substituted
  invite key.
- A device's private key must be protected by Android Keystore-backed
  platform storage where available. Never upload private keys.
- A member removal increments the workspace key version and rotates the
  workspace key. New changes use the new key and new member envelopes are
  created only for remaining devices. Previously downloaded plaintext or old
  keys cannot be remotely erased from a device that was already authorised.
- Recovery must be designed before key rotation ships: losing all authorised
  devices and the workspace recovery material must not silently make a family
  workspace unrecoverable.

## Sync protocol

- Do not upload or overwrite a live SQLite database file.
- Represent mutations as immutable, idempotent change events with globally
  unique change IDs, workspace ID, device ID, per-device sequence, entity ID,
  entity revision, operation, schema version and creation time.
- Encrypt the event batch before writing it to Drive. The Drive object name
  should not reveal merchant names, categories, amounts or personal identities.
- Each device stores a durable outbound queue and inbound cursor locally.
- Uploads use create-only immutable objects. A retry must reuse the same
  change ID and ciphertext; do not create a second logical mutation after an
  uncertain network result.
- Downloads verify object bounds, workspace ID, key version, authentication
  tag, device signature and replay/duplicate state before applying changes.
- Use tombstones for deletes. Do not physically remove a record until the
  workspace's retention/acknowledgement policy makes compaction safe.
- Concurrent edits to the same financial record create a visible conflict.
  The user chooses the authoritative version or explicitly resolves fields.
  Never silently apply last-write-wins to amount, date, account or payment data.
- Use bounded batches, exponential backoff with jitter, resumable upload where
  supported, and storage quota/error reporting. Do not sync raw SMS inbox
  content; only user-confirmed, sanitised ledger records and explicitly
  selected workspace settings may sync.

## Invitation and access lifecycle

1. Owner creates a family workspace locally and chooses a shared Drive folder.
2. Owner starts an invitation for a specific member and selects the permissions.
3. Invitee installs the app, creates their own local keys and signs in to their
   own Google account.
4. Devices exchange public keys using a QR challenge and confirm a short
   fingerprint out of band.
5. Owner authorises the invitee device and shares the Drive folder with the
   invitee's Google account. The workspace key is wrapped to that device's
   public key and uploaded as an encrypted key envelope.
6. Invitee verifies the invitation and decrypts the workspace key locally.
7. Every local query and write is scoped to the selected workspace and checked
   against the member's permission set.
8. Revocation blocks future sync, removes Drive access where possible, rotates
   the workspace key and records a signed membership event.

A Drive folder share alone is not a family invitation. A workspace key alone
is not proof of membership. Both storage access and cryptographic authorisation
are required.

## Encrypted automatic backup

- Finish and test the existing local encrypted backup export/restore format
  before enabling cloud backup.
- Use a user-selected Drive folder (personal backups private to that account;
  family workspace sync files in the explicitly shared folder).
- Encrypt each complete backup locally with a backup-specific key derived from
  a recovery passphrase using the existing versioned Argon2id/AES-256-GCM
  package format.
- Upload immutable backup generations. Retain multiple known-good generations
  and verify size and hash after upload.
- Never upload the live SQLCipher database/WAL files or a plaintext logical
  snapshot.
- Restore to a staging area, authenticate and validate the full package,
  preview its date and record counts, require explicit confirmation, then
  atomically activate it. Preserve the current database if any validation or
  activation step fails.
- Backup passphrase recovery and family workspace-key recovery are separate
  concerns and must be clearly explained in the UI.

## Failure and threat cases

The implementation must test: offline edits, duplicate uploads, lost responses,
partial downloads, corrupted objects, wrong workspace keys, revoked members,
key rotation, device loss, Drive permission removal, full Drive quota, expired
OAuth tokens, two devices editing the same record, clock skew, interrupted
restore, app reinstall, recovery-passphrase loss, and stale background jobs.

The threat model assumes Google Drive and its transport can observe file names,
sizes, timestamps and sharing metadata, but cannot decrypt authenticated
ciphertext. It does not protect against a compromised/unlocked phone, a member
copying data they were legitimately allowed to view, screenshots, or a member
retaining old workspace keys after removal.

## Delivery sequence and release gates

1. Workspace data model and cryptographic change-envelope primitives.
2. Workspace-scoped database migration and complete query/write isolation.
3. Device identity, QR invitation, authenticated key exchange, member roles,
   permission enforcement and revocation/key rotation.
4. Local encrypted backup export/restore covering every table and attachment.
5. Google Drive OAuth, selected-folder access, encrypted backup generations.
6. Encrypted change-log synchronisation, offline queue, idempotency and
   conflict-resolution UI.
7. Multi-device security, migration, recovery and target-device tests.

Do not call family sharing, cloud backup, or multi-device sync complete until
all release gates pass on at least two physical Android devices. Keep main
unchanged until the user explicitly approves a merge.
