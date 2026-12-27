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

This is a containment barrier, not completed multi-workspace isolation. The
legacy Store still has unscoped queries, joins, aggregates, attachment paths,
workers, exports and backup/restore flows. Family workspace records therefore
cannot be enabled in this database yet. The next implementation must introduce
a validated workspace context at every repository boundary and scope all
queries, writes, joins, reports, workers, attachments and backup operations
before replacing the personal-only triggers with multi-workspace access.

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
