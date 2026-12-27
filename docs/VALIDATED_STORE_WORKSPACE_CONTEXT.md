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
- Automated tests cover Store-level foreign-workspace ledger filtering, account visibility, owner-only backup access, stable record identity, Lamport updates, tombstones, malformed workspace/device IDs, attachment workspace binding and legacy attachment decryption.

## Security boundary and limitations

This is a **personal-workspace containment and Store-scoping stage**, not a completed family-workspace implementation.

- The runtime deliberately supports one personal workspace per local database. Family workspace creation and activation remain blocked.
- The local database still uses the installation's SQLCipher data key. Separate 256-bit keys per personal/family workspace, X25519 device keypairs, invitation key wrapping, member revocation/key rotation and device-to-device key exchange are not implemented.
- Google Drive OAuth, shared-folder permissions, encrypted delta sync, conflict review and automatic cloud backup are not implemented.
- Account-level policy is wired into Store account operations, but complete cross-workspace integration coverage for every table, report, attachment, worker, export and restore path is still required before family workspaces can be enabled.
- CI tests are not a substitute for testing SQLCipher contention, SMS permissions, WorkManager delays, Samsung battery restrictions, attachment migration and restore on physical Android devices.

Do not enable family sharing or upload family financial data at this stage.

## Next implementation gates

1. Add cross-workspace integration tests for dues, account payments, recurring bills, budgets, SMS tables, reports, CSV exports, attachments and both backup/restore paths.
2. Run physical-device tests for SMS worker SQLCipher access, background scheduling, attachment migration and recovery restore.
3. Add explicit device identity lifecycle and protected X25519 key management, with documented platform guarantees and a safe fallback where hardware-backed support is unavailable.
4. Implement verified invitations, per-workspace key wrapping, revocation and key rotation.
5. Test Google Drive Picker and `drive.file` permissions using two separate Google accounts before implementing encrypted append-only delta sync.
6. Enable family workspaces only after all isolation and revocation acceptance tests pass.
