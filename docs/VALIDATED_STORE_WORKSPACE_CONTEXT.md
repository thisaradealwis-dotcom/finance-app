# Local workspace isolation and Store security

## Implemented

- Production Store startup loads a validated `WorkspaceContext` after schema migration.
- Startup requires exactly one active personal workspace, an active local OWNER membership, and exactly one active local device identity. Workspace and device IDs must be UUID v4 values.
- Startup rejects non-personal workspaces and rejects scoped financial/SMS tables containing records outside the active personal workspace.
- SQLite triggers continue to block family workspace creation/activation and reject non-personal scoped-record inserts or workspace reassignment.
- All Store query, insert, update and delete operations for `WorkspaceSchema.scopedTables` pass through workspace-aware wrappers. Reads and mutations receive a `workspace_id` predicate; new records are stamped with the validated workspace, device and creator IDs.
- Conflict-replace updates preserve immutable `record_id` and `created_by`, stamp the current device, advance `lamport_clock`, and keep `is_deleted` aligned with the legacy deletion flag. Direct updates advance each affected row's Lamport clock and monotonic `updated_at`, including soft-delete tombstones.
- Bill photos are stored under `bills/{workspace_id}/`. New attachment ciphertext uses format v2 with workspace ID and attachment ID bound into AES-GCM AAD. Startup migrates legacy flat-folder files, reads format v1 for compatibility, and re-encrypts legacy files as workspace-bound v2. The migration includes recovery handling for interrupted upgrades.
- The Android weekly SMS worker no longer creates an unscoped legacy table. It verifies the active personal workspace, owner membership, exactly one active local owner device and the scoped SMS table schema; rejects foreign-workspace rows; and stamps workspace, record, device and creator metadata. It never writes ledger transactions.
- Store account operations consult live membership and account-visibility policy. Account lists omit hidden accounts; payment history requires view access; account edits and payments require edit access; account creation requires owner/admin privileges. Authorization is checked in the same SQLite transaction as account mutations.
- Complete financial backups and full recovery restore are restricted to the active workspace owner, with authorization rechecked inside the database transaction.
- Automated tests cover Store-level foreign-workspace ledger filtering, account visibility, owner-only backup access, stable record identity, Lamport updates, tombstones, malformed workspace/device IDs, attachment workspace binding, legacy attachment decryption, and recovery export/restore rejection of foreign-workspace records.
- A separate device-identity foundation now generates X25519 key-agreement and Ed25519 signing identities, validates persisted key pairs, derives context-bound HKDF-SHA-256 wrapping keys, and signs/verifies device messages. Secure startup binds public keys to the active `workspace_devices` row and refuses key substitution. Private seeds are stored through the secure-storage abstraction; hardware-backed protection is not yet verified.

## Security boundary and limitations

This is a **personal-workspace containment and Store-scoping stage**, not a completed family-workspace implementation.

- The runtime deliberately supports one personal workspace per local database. Family workspace creation and activation remain blocked.
- The local database still uses the installation's SQLCipher data key. Separate 256-bit keys per personal/family workspace, actual workspace-key wrapping/use, invitation protocol, member revocation/key rotation and device-to-device sync are not implemented. X25519/Ed25519 identity primitives exist but are not yet bound to the persisted workspace-device registry.
- Google Drive OAuth, shared-folder permissions, encrypted delta sync, conflict review and automatic cloud backup are not implemented.
- Account-level policy is wired into Store account operations. Recovery export/restore has explicit foreign-workspace rejection tests, but physical-device tests and further coverage of reports, native workers, exports and attachment lifecycle remain required before family workspaces can be enabled.
- Device private seeds currently use the platform secure-storage adapter with protection status `platform_secure_storage_unverified`. Hardware-backed storage and key invalidation behavior have not been proven on physical devices. The public-key registration is local only; it is not authenticated to another user/device.
- CI tests are not a substitute for testing SQLCipher contention, SMS permissions, WorkManager delays, Samsung battery restrictions, attachment migration and restore on physical Android devices.

Do not enable family sharing or upload family financial data at this stage.

## Next implementation gates

1. Complete coverage of reports, exports, attachments and native worker paths; run physical-device tests for SQLCipher worker access, background scheduling, attachment migration and recovery restore.
2. Verify secure-storage and Android Keystore behavior on physical devices, including backup/restore and key invalidation; document hardware-backed guarantees or use a clearly identified software-protected fallback.
3. Add signed enrollment and out-of-band public-key fingerprint verification; current local key registration is not remote authentication.
4. Design and test a versioned, replay-resistant invitation and workspace-key wrapping protocol with QR fingerprint verification and explicit acceptance.
5. Implement member revocation and key rotation, then test Google Drive Picker and `drive.file` permissions with two separate Google accounts before encrypted append-only delta sync.
6. Enable family workspaces only after all isolation, key-revocation and cross-device acceptance tests pass.


## Signed device-enrollment handshake foundation

The development branch now includes `lib/workspace/device_enrollment_protocol.dart`:

- A short-lived (1–30 minute) invitation offer binds workspace ID, one-time invitation ID, inviter device ID, X25519/Ed25519 public keys and a random 256-bit challenge.
- The inviter signs the canonical offer fields with its Ed25519 device identity.
- The accepting device returns a signed acceptance bound to the offer digest, workspace, invitation and accepting device public keys.
- Verification rejects invalid signatures, expired offers, changed workspace/invitation fields and acceptance replay against a different offer.
- Both devices can derive the same 20-character pairing fingerprint from the two public identities and the workspace/invitation context for comparison over a separate trusted channel.

This is a protocol primitive, not a complete invitation workflow. It does **not** persist or consume one-time invitation IDs, authenticate a human owner, establish Drive folder permissions, add membership, wrap or distribute a workspace key, rotate keys, or protect against a compromised device clock. The application must compare the fingerprint out of band and require explicit owner approval before any workspace key is wrapped. Invitation IDs must be stored and atomically marked consumed by the future enrollment repository. Family workspaces remain disabled.


## One-time invitation ledger foundation

A durable `workspace_enrollment_invitations` table and `EnrollmentInvitationRepository` now provide:

- Unique invitation IDs with workspace, creator-device, signed-offer digest, creation and expiry metadata.
- Pending, consumed, revoked and expired states.
- Conditional state transition from pending to consumed, requiring the expected workspace, creator, offer digest, unexpired time, distinct accepting device and explicit out-of-band fingerprint confirmation.
- Replay prevention: only one pending-to-consumed update can succeed.
- Expired pending invitations are marked expired; revoked/consumed invitations cannot be consumed again.
- Duplicate invitation IDs fail rather than replacing existing rows.

**Transaction requirement:** the repository must be given a SQLite transaction executor, and invitation consumption must be committed in the same transaction as membership and device registration. The current code provides this primitive and tests its transactional use; it is not yet wired to a user-facing invite flow.

The table does not itself authenticate the owner, verify signatures, prove the out-of-band fingerprint, grant Drive access, or distribute workspace keys. Those checks must be performed by the orchestration layer before consume(), and family workspaces remain disabled.


## X25519 workspace-key distribution primitive

The branch now includes `WorkspaceKeyDistribution` and `WorkspaceKeyEnvelope`:

- The sender derives a context-specific 256-bit wrapping key using the existing X25519/HKDF device identity primitive.
- The wrapping context binds workspace ID, invitation ID and both device public identities.
- The workspace's 32-byte key is encrypted with AES-256-GCM using fresh nonce and associated data.
- The envelope is signed by the sender's Ed25519 device identity.
- The envelope identifies the recipient device and binds both its X25519 and Ed25519 public keys.
- Unwrap requires the original signed offer and acceptance, verifies them again, checks both public identities and owner fingerprint approval, verifies the envelope signature, then authenticates/decrypts the key.
- The envelope serializes ciphertext and metadata only; the raw workspace key is not serialized.

**Not yet implemented:** persisting the workspace key into a dedicated secure key store; a user-facing fingerprint confirmation screen; atomic enrollment orchestration joining invitation consumption, membership/device registration and key import; Drive permissions; member removal and key rotation. The exact 20-character pairing fingerprint must now be supplied and is recomputed from both public device identities; callers still need a real UI to display and confirm it. This primitive must not be used by background jobs or automatic enrollment.

The existing secure-storage adapter does not currently prove hardware-backed key protection. Family workspace activation and financial-data sharing remain disabled.


## Versioned workspace-key storage primitive

`WorkspaceKeyVault` now stores 256-bit workspace keys through the existing platform secure-value abstraction. Each (workspace, version) key is immutable; activation verifies that the requested key exists; rotation requires a strictly increasing version and retains prior versions for historical decryption. The implementation does not claim hardware-backed protection: the Android secure-storage plugin encrypts values at rest, but hardware-backed key attestation has not been verified. A production revocation workflow must distribute the new version to all remaining members before activating it and must never expect deleting a local key to erase copies held by an offline or previously authorized device.


## Encrypted append-only delta journal

The local schema now provisions an encrypted-delta outbox, inbox and conflict-history journal. Outgoing and incoming records contain only the serialized AES-256-GCM envelope (ciphertext plus public routing/version metadata). The journal enforces workspace matching, local-device authorship for outgoing changes, immutable change IDs, idempotent receipt handling and upload/application receipts. Conflicting losing versions can be retained as encrypted envelopes with a reason for audit.

The delta envelope binds workspace, device, change ID, record ID, Lamport clock, key version and creation time into AES-GCM associated data. Object names follow `{workspace_id}/{device_id}_{lamport_clock}_{change_id}.enc`. Conflict ordering uses Lamport clock, then device ID, then change ID; the losing encrypted version must be persisted in conflict history.

**Still not connected to Drive:** no OAuth consent, folder selection, Drive file listing/upload/download, background scheduling, cross-device apply transaction, or two-account verification has been implemented. The journal is a local persistence primitive only. No family workspace is activated and no personal records are uploaded.


## Signed key-rotation distribution primitive

`WorkspaceKeyRotationProtocol` now supports an owner-signed manifest that identifies the next key version and exact recipient-device set. It creates a separate X25519/HKDF + AES-256-GCM envelope for each listed device, binds the envelope to the manifest digest and recipient identity, and signs each envelope with the owner Ed25519 key. A device omitted from the manifest cannot unwrap the new key. `WorkspaceKeyVault` stores immutable versions, requires exact acknowledgement-set coverage before activation, permits safe retry of an installed-but-inactive version, and rejects activation rollback.

**Not yet integrated:** the application does not yet derive the authoritative active-device set from membership, revoke Drive access, persist rotation manifests/envelopes, collect signed acknowledgements from all remaining devices, or atomically revoke a member and start rotation. The protocol is a cryptographic primitive, not a completed member-removal workflow. Offline or previously authorized devices can still retain old keys and decrypt historical material.


Rotation now also has a signed acknowledgement primitive. A recipient signs an acknowledgement only after the exact envelope has been successfully unwrapped. The owner verifies the acknowledgement against the signed manifest, the sender-signed envelope and the exact recipient public identity. Key activation can be gated on a complete envelope-and-acknowledgement set for every device listed in the rotation manifest.

This remains a protocol layer: no app screen or Drive workflow currently collects and persists these acknowledgements, and the manifest recipient list is not yet derived from a live authoritative membership query. Do not use this as an operational member-removal feature until those integrations and cross-device tests exist.


Delta authorship is now also authenticated: every delta is signed with the author's Ed25519 device identity, and decryption requires the trusted registered sender public key. The local outbox checks the local device signing identity; the inbox rejects deltas not signed by the trusted sender key. This prevents a member holding the shared workspace AES key from impersonating another device in the delta metadata.


## Direct Google Drive REST transport

A Drive v3 transport primitive now supports app-created folder creation, bounded multipart upload of encrypted blobs, paginated folder listing, bounded download, folder writer permission creation and permission revocation. It accepts short-lived access tokens from an injected provider; it does not persist OAuth credentials or send data to a company-operated server.

**Not yet operational in the app:** Google Sign-In consent/account selection, Drive Picker selection for shared folders, token refresh/revocation lifecycle, storage of folder/permission IDs, sync scheduling, outbox upload/inbox download/apply orchestration, retry/backoff, and two-account tests. The intended least-privilege scope is `drive.file`; because shared folders selected by another account may not be visible to this app without Picker authorization, this must be tested on two independent Google accounts before enabling sharing. No Drive uploads are currently initiated by the app.
