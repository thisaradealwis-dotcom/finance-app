# Workspace Repository POC — Security Boundary

**Status:** Experimental, synthetic-database proof of concept.  
**Branch:** `chatgpt/workspace-repository-poc`  
**Depends on:** the schema shape prototyped in PR #22.  
**Production status:** Not wired into `Store.open()`, screens, imports, backup/restore or the live financial database.

## What this proves

The repository POC demonstrates a narrow, testable data-access contract for transaction entries:

- Every query is constrained by the selected workspace.
- Membership must be active, marked `verified`, and match the supplied verified-principal digest.
- Membership role and account grants are re-read from persistence for each operation; write paths re-check them inside the write transaction.
- Owners can access all entries in their own workspace.
- Non-owners can access only entries assigned to explicitly allowed financial accounts. An empty allow-list grants no access.
- Members can create records in visible accounts and edit/delete only their own records.
- Admins can manage records within their workspace and visible accounts.
- Read-only members cannot write.
- Workspace and creator fields are derived from the session context, not supplied in the entry payload.
- Record IDs alone do not authorise access. Inaccessible records return the same not-found result as absent records.

## Critical limitations — do not treat this as production security

1. **Authentication is not implemented here.** `WorkspacePocSession` is an input contract for a future trusted session resolver. The caller must not construct it from UI state, route arguments, stored preferences or user-editable values. The current POC does not cryptographically prove that the digest belongs to the device.
2. **The current application schema does not yet link entries to financial accounts.** The existing `entries` table has no `account_id`. The POC test schema adds it to demonstrate account allow-list enforcement. Before integration, the product must decide how legacy entries are associated with accounts. Do not guess or silently assign financial records to accounts.
3. **The PR #22 migration prototype does not add `account_id` or enforce composite workspace/account foreign keys.** The schema and repository prototypes are not yet an integrated, approved migration.
4. **This POC covers entries only.** Dues, financial accounts, statement links, bill items, attachments, imports, SMS ingestion, dashboards, reminders, AI context, backup and restore remain outside this implementation.
5. **The current production Store still exposes unscoped global methods.** This POC does not make those methods safe. Shared workspaces must remain disabled until every data path is moved behind the trusted scoped repository.
6. **Production SQLCipher integration, key lifecycle, encrypted backup/restore, key rotation and physical-device verification remain separate release gates.**

## Required next work before production integration

1. Reconcile PR #20 access policy, PR #22 schema migration and this repository contract on a single reviewed base.
2. Define and implement a trusted authenticated-session resolver; make it impossible for widgets or callers to supply member identity or role.
3. Decide and migrate the financial-account relationship for existing transactions without inventing account ownership.
4. Extend repository coverage to every Store operation and related table, including parent-child and attachment relationships.
5. Add database-level constraints for workspace-aware foreign keys and uniqueness, not just Dart checks.
6. Migrate all current Store call sites together and remove unrestricted Store exposure from screens/services.
7. Run the full isolation matrix, regression suite, migration/rollback tests and SQLCipher-backed integration tests.
8. Keep shared workspaces disabled until cryptographic identity, workspace keys, revocation/key rotation and encrypted recovery are complete.

## Safety rule

This branch is a reviewable implementation prototype only. It must not be merged into production or connected to the production database merely because its synthetic tests pass. No production migration, data movement, release or PR merge is authorised by this work.
