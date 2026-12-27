# Validated Store workspace context

## Implemented

- Production Store startup now loads a validated `WorkspaceContext` after schema migration.
- The context requires exactly one active personal workspace.
- The local owner membership must exist, be active, and have the OWNER role.
- Store startup rejects non-personal workspaces and rejects any scoped financial/SMS table containing rows outside the active personal workspace.
- Test Store construction also requires an explicitly loaded context, preventing tests from silently bypassing the startup gate.

## Security boundary

This is a fail-closed personal-workspace gate, not completed multi-workspace isolation. Existing Store queries and writes have not yet all been rewritten to include explicit `workspace_id` predicates or account-level authorization. The current SQLite personal-only triggers and startup invariant remain essential containment controls.

Family workspace creation/activation, family invitations, multi-device sync and Drive operations must remain disabled. Do not treat the context object as proof that family sharing is ready.

## Next implementation gates

1. Refactor every Store read, update, delete, join, aggregate and pagination query to scope by the validated workspace ID.
2. Stamp workspace metadata on every insert and preserve it on updates.
3. Scope background workers, attachments, reports, backup/restore and exports.
4. Add negative integration tests for cross-workspace reads and writes.
5. Only then consider enabling family workspaces.
