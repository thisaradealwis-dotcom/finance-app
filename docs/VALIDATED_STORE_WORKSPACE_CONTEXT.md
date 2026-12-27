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
