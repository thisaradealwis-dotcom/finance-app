# Stage 1 — workspace database foundation

## Implemented
- One private personal workspace is created during migration.
- Existing records retain their legacy IDs and financial values and are
  assigned workspace_id, UUID v4 record_id, device_id, updated_at,
  lamport_clock, is_deleted and created_by metadata.
- Workspace, membership, device and per-account visibility tables are created.
- Roles are constrained to OWNER, ADMIN, MEMBER and READ_ONLY.
- Legacy deleted flags are copied into is_deleted; future updates mirror them.
- Migration is repeatable.

## Fail-closed containment currently implemented
SQLite BEFORE INSERT and BEFORE UPDATE triggers reject any scoped-table record
whose workspace_id is not the single active personal workspace. Startup also
verifies that exactly one active personal workspace exists and that every
scoped-table row belongs to it. This prevents the current legacy Store from
accidentally reading family rows in the same database.

This is a containment barrier, not completed multi-workspace isolation.
Database triggers reject family workspace creation/activation, reject scoped
records outside the single active personal workspace, and prevent deletion of
the personal workspace. Startup verifies the invariant.

Recovery restore now preserves local workspace identity and membership rather
than deleting/recreating the workspace registry. It validates that every
scoped record in the recovery payload belongs to the current personal
workspace before replacing application data. This avoids a temporary
unprotected interval during restore.

The legacy Store still has unscoped queries, joins, aggregates, attachment
paths, workers and exports. They are currently contained by the single-
workspace database invariant; they are not yet safe for multi-workspace use.
Before enabling family workspaces, introduce validated workspace context at
every repository boundary and scope all queries, writes, joins, reports,
workers, attachments, exports and backup operations, then add cross-workspace
integration tests.

## Design decisions
- Existing primary keys are preserved; record_id is a separate UUID v4.
- Local SMS data remains local and raw SMS content must never be synced.
- Device key protection is marked not_assessed. No X25519 keypair or
  hardware-backed private key is claimed by this stage.
- Lamport clocks start at zero; mutation/event code must increment them
  transactionally. Timestamps are not causal ordering.
- Existing uniqueness constraints need workspace-aware redesign before
  multiple workspaces can safely store overlapping logical keys.

## Verification
test/workspace_schema_test.dart covers row preservation, UUID metadata and
repeatable migration. CI and physical-device validation remain required.
