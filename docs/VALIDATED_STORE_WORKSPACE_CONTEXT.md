# Validated Store workspace context

## Implemented

- Production Store startup now loads a validated `WorkspaceContext` after schema migration.
- The context requires exactly one active personal workspace.
- The local owner membership must exist, be active, and have the OWNER role.
- Store startup rejects non-personal workspaces and rejects any scoped financial/SMS table containing rows outside the active personal workspace.
- Test Store construction also requires an explicitly loaded context, preventing tests from silently bypassing the startup gate.\n- Store query/insert/update/delete operations now pass through workspace-aware wrappers. Every table in `WorkspaceSchema.scopedTables` receives a `workspace_id` predicate for reads and mutations, and inserts are stamped with the validated workspace ID. Mismatched workspace IDs are rejected.\n- Automated Store tests insert a synthetic foreign-workspace ledger row after disabling the DB insert trigger and verify that `allIds`, month views and paginated search still cannot read it. A normal Store insert is stamped with the active personal workspace.

## Security boundary

This is a fail-closed personal-workspace gate with Store-level workspace scoping now implemented. It is not yet production-ready multi-workspace isolation: native worker access, attachment directory/access checks, account-level ACL enforcement, and every non-Store access path still require dedicated scoping and integration tests. The current SQLite personal-only triggers and startup invariant remain essential containment controls.

Family workspace creation/activation, family invitations, multi-device sync and Drive operations must remain disabled. Do not treat the context object as proof that family sharing is ready.

## Next implementation gates

1. Refactor every Store read, update, delete, join, aggregate and pagination query to scope by the validated workspace ID.
2. Stamp workspace metadata on every insert and preserve it on updates.
3. Scope background workers, attachments, reports, backup/restore and exports.
4. Add negative integration tests for cross-workspace reads and writes.
5. Only then consider enabling family workspaces.
