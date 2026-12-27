# Validated Store workspace context

## Implemented

- Production Store startup now loads a validated `WorkspaceContext` after schema migration.
- The context requires exactly one active personal workspace.
- The local owner membership must exist, be active, and have the OWNER role.
- Store startup rejects non-personal workspaces and rejects any scoped financial/SMS table containing rows outside the active personal workspace.
- Test Store construction also requires an explicitly loaded context, preventing tests from silently bypassing the startup gate.\n- Store query/insert/update/delete operations now pass through workspace-aware wrappers. Every table in `WorkspaceSchema.scopedTables` receives a `workspace_id` predicate for reads and mutations, and inserts are stamped with the validated workspace ID. Mismatched workspace IDs are rejected.\n- Workspace IDs are validated as UUID v4 before being used in filesystem paths. Store startup also requires exactly one active local owner device identity; inserts stamp that device ID and the active member ID, while updates retain the original creator and stamp the current device.\n- Bill photos are stored under `bills/{workspace_id}/`; new attachment ciphertext uses format v2 with workspace ID and attachment ID bound into AES-GCM AAD. The startup migration moves legacy flat-folder files, decrypts format v1 where necessary, and re-encrypts them as workspace-bound v2 files. The migration has recovery handling for interrupted format upgrades.\n- The Android weekly SMS worker no longer creates a legacy unscoped table. It verifies the active personal workspace, owner membership, exactly one active local owner device and scoped SMS table schema, rejects foreign workspace rows, and explicitly stamps workspace/record/device/owner metadata on inserted SMS review rows. It still never writes ledger transactions.\n- Store account operations now consult the live membership and account-visibility policy: account lists omit hidden accounts, payment history requires view access, account edits/payments require edit access, and account creation requires owner/admin privileges. Authorization is checked inside the same SQLite transaction as account mutations and privileged backup/restore operations. Full backups and full recovery restore are restricted to the active workspace owner.\n- Conflict-replace updates preserve `record_id`, `device_id` and `created_by`, advance `lamport_clock`, and keep `is_deleted` aligned with the legacy deletion flag. Direct updates now advance each affected row's Lamport clock and monotonic `updated_at` without replacing record identity. This includes soft-delete tombstones and pending SMS processing changes.\n- Automated Store tests insert a synthetic foreign-workspace ledger row after disabling the DB insert trigger and verify that `allIds`, month views and paginated search still cannot read it. Attachment tests verify that ciphertext cannot be decrypted under another workspace ID and that v1 files remain readable for migration.

## Security boundary

This is a fail-closed personal-workspace gate with Store-level workspace scoping now implemented. It is not yet production-ready multi-workspace isolation: native worker access, attachment directory/access checks, account-level ACL enforcement, and every non-Store access path still require dedicated scoping and integration tests. The current SQLite personal-only triggers and startup invariant remain essential containment controls.

Family workspace creation/activation, family invitations, multi-device sync and Drive operations must remain disabled. Do not treat the context object as proof that family sharing is ready.

## Next implementation gates

1. Refactor every Store read, update, delete, join, aggregate and pagination query to scope by the validated workspace ID.
2. Stamp workspace metadata on every insert and preserve it on updates.
3. Scope background workers, attachments, reports, backup/restore and exports.
4. Add negative integration tests for cross-workspace reads and writes.
5. Only then consider enabling family workspaces.
