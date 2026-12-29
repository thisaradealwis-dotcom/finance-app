# Workspace Repository Boundary — Phase 2 Design Gate

**Status:** Design only. No production schema or runtime behaviour is changed by this document.  
**Owner:** ChatGPT — database/data architecture and security boundary.  
**Product approval:** Required before production schema migration or data migration.

## 1. Why this work is required

The current `lib/store.dart` implementation is a single-user, global SQLite store (schema version 11). Its financial records are not partitioned by workspace. In particular:

- `entries`, `dues`, `links`, `financial_accounts`, and `bill_items` have no `workspace_id`.
- Read methods such as `month()`, `all()`, `allIds()`, `links()`, `unpaidDues()`, `financialAccounts()`, and `billItems()` query globally or by record ID alone.
- Write paths such as `save()`, `saveNewEntries()`, `delete()`, `saveDue()`, `saveFinancialAccount()`, `saveBillExpense()`, and `applyImport()` do not establish workspace membership or account visibility.
- `backup()` exports the whole local financial dataset; `restore()` merges records into the whole database.
- `bill_items` are children of entries and must inherit exactly the same workspace boundary.
- The current `WorkspaceAccessPolicy` is a pure domain policy. It is not invoked by `Store` and is not an authentication mechanism.

Adding checks only in widgets or screens is insufficient. A caller could bypass the UI and call the store directly. A workspace identifier supplied by a widget is also not proof that the caller belongs to that workspace.

## 2. Scope classification

### Financial data that must be workspace-scoped

At minimum, the migration must scope:

| Table | Required boundary |
|---|---|
| `entries` | workspace + creator/member ownership + account visibility |
| `dues` | workspace + creator/member ownership |
| `financial_accounts` | workspace + account-level visibility |
| `links` | workspace + linked financial account/statement context |
| `bill_items` | same workspace as parent entry; never independently accessible |
| backup/restore payloads | explicit workspace ID; never implicit whole-database export for shared workspaces |

### Device-local or user-local data

SMS source discovery/rules, pending SMS capture, SMS audit and local parsing preferences should remain device/user-local unless a separate product decision explicitly makes them workspace data. Raw SMS bodies must not be synchronised as a shortcut to sharing. Only reviewed, permitted financial records should enter a workspace ledger.

Bill attachment files must be addressed through a workspace-scoped parent entry. A filename or entry ID alone must not authorise attachment access.

## 3. Proposed persistence model — subject to Product Owner approval

A future schema migration should introduce durable workspace identity and membership records. The exact SQL and migration version must be reviewed against the then-current `main` branch before implementation.

Proposed logical entities:

- `workspaces`: stable workspace ID, type (personal/shared), owner reference, creation/update metadata and status.
- `workspace_members`: stable member ID, workspace ID, authenticated-principal binding, role, join/revocation timestamps and status.
- `workspace_member_accounts`: explicit allow-list of financial account IDs visible to each non-owner member.
- `workspace_invitations`: workspace, inviter, recipient binding, invited role, expiry, status and accepted/revoked timestamps.
- Financial tables gain a non-null `workspace_id` and `created_by_member_id` where authorship is meaningful.
- Child tables use composite workspace-aware relationships. For example, a bill item must reference an entry using both `workspace_id` and `entry_id`, preventing cross-workspace attachment.
- Add indexes beginning with `workspace_id` for the common read/write paths.
- Use database constraints and repository validation together; neither is a substitute for the other.

Do not infer that an existing record belongs to a family/shared workspace. During migration, every existing record must be assigned to the user's existing personal workspace, preserving IDs, values, timestamps, soft-delete state, links and attachments. A shared workspace must start empty until the owner deliberately shares selected data.

## 4. Trusted request context

The repository boundary must receive a trusted, immutable request context created by the authentication/session layer. It must not accept a caller-selected `memberId`, `principalDigest`, role, or account allow-list as proof of identity.

The current `principalDigest` in the workspace domain model is an opaque identifier only. It does not prove possession of a key or authenticate a device. Until a proper device identity and workspace-key design is implemented, shared-workspace repository access must remain disabled.

The trusted context must resolve:

1. The authenticated local user/device principal.
2. The selected workspace, verified as accessible to that principal.
3. The active membership record and current role.
4. The account allow-list from persisted membership data.
5. The current workspace-key availability and successful unlock state.

No financial query may run before the primary encrypted store is opened through the approved authentication flow.

## 5. Repository enforcement contract

Every repository operation must apply both membership/role policy and SQL-level workspace scoping.

### Reads

- Every financial query includes `workspace_id = ?`.
- Account-sensitive queries additionally constrain account IDs to the persisted allow-list for non-owners.
- Record-by-ID queries include workspace ID and account visibility; IDs are not access tokens.
- Bill-item reads join to the parent entry on both workspace ID and entry ID.
- Counts, search, summaries, exports, statement reconciliation and AI context must use the same scoped query path. No global aggregation may leak hidden-account totals.
- Return an empty/not-found result for inaccessible records where distinguishing forbidden IDs would disclose their existence.

### Writes

- Create operations derive workspace and creator IDs from trusted context, never from UI-provided record fields.
- Update/delete operations scope by workspace and record ID, then verify account visibility and ownership/role inside the same database transaction.
- Members may edit/delete only their own records where policy permits; admins/owners may manage records only within their workspace and visible accounts.
- Batch imports, SMS ingestion, bill capture and statement matching must validate every row before commit. One unauthorised row must abort the batch.
- Related writes (entry + bill items, entry + statement link, membership + invitation acceptance) must be atomic.
- Re-check active membership inside the write transaction so a concurrent revocation cannot race a write.
- Never expose an unrestricted raw database handle to UI, feature services or plugins.

### Backup and restore

- Export must require an explicit workspace and include only its authorised records and attachments.
- Restore must reject records whose workspace identity does not match the selected target or whose relationships cross workspace boundaries.
- A restore must not overwrite another workspace or silently merge a personal backup into a shared workspace.
- Backup encryption and workspace key envelopes are separate release gates. SQL row scoping alone does not provide encrypted multi-device sharing.

## 6. Required tests before enabling shared workspaces

1. Owner sees all records in their workspace but no records in another workspace.
2. Admin/member/read-only cannot read records outside their workspace.
3. Account allow-lists are enforced in list, detail, search, dashboard totals, export and AI-context queries.
4. Changing a UI-supplied workspace/member/account ID cannot elevate access.
5. Member cannot edit/delete another member's record by guessing its ID.
6. Read-only cannot mutate through any store method, import path or batch operation.
7. Revocation blocks subsequent reads and writes, including a write racing with revocation.
8. Cross-workspace bill-item, statement-link and attachment references are rejected.
9. A mixed-authorisation import is fully rolled back.
10. Backup/restore cannot cross workspace boundaries or leak hidden accounts.
11. Migration assigns every existing record to the personal workspace without data loss or silent reassignment.
12. Fuzz/property tests cover role × operation × account visibility × record owner combinations.
13. Tests verify no unscoped financial query remains in production repository code.

## 7. Dependency and release gates

Shared-workspace persistence must not be enabled until all of these are satisfied:

- [ ] Product Owner approves the schema and migration plan.
- [ ] SQLCipher is integrated into the production store; the current SQLCipher/Keystore work is still an isolated POC and does not encrypt the production database.
- [ ] A secure device identity/authentication binding exists; opaque principal digests are not accepted as proof.
- [ ] Workspace keys are independently random and protected by authenticated key envelopes; no hidden vendor master key.
- [ ] Invitation authenticity, recipient binding, expiry, replay protection and atomic acceptance are implemented.
- [ ] Revocation blocks future access and rotates/re-wraps the workspace key so removed members cannot access future data.
- [ ] Backup/restore is encrypted, workspace-aware and recovery-tested.
- [ ] Full migration, regression, security and physical-device tests pass.

Until then, keep the current personal finance workflow operational and keep shared-workspace access disabled. Do not retrofit partial checks into the current global store and describe that as secure sharing.

## 8. Immediate implementation sequence

1. Product Owner reviews this design gate and approves the proposed migration direction.
2. Rebase the workspace domain PR onto the latest main and independently review its policy semantics.
3. Complete production SQLCipher integration and key lifecycle gates before moving financial records into a shared encrypted store.
4. Implement workspace schema and a one-time, transactional migration that assigns legacy data to the personal workspace only.
5. Introduce a repository facade with trusted session context; migrate every caller off unrestricted store methods.
6. Add the full cross-workspace isolation and regression test matrix.
7. Enable shared-workspace UI only after the repository, cryptographic and recovery gates pass.

**Non-goal of this document:** it does not implement a migration, turn on shared workspaces, change the current database, or authorise a release.


## 9. Current application call-site inventory (main at commit `b2b8785f5e86abfbcca9ac74d0a9376f15f1c430`)

A source inspection of the current Dart application identified the following direct Store consumers. This is a migration inventory, not proof that every call is a security leak today; it identifies the places that must be moved behind the scoped repository before shared workspaces are enabled.

| Area / file | Current Store usage | Required workspace treatment |
|---|---|---|
| `lib/screens/home.dart` | month/all, whole-store backup and restore | Scope dashboard and aggregates; backup/restore must require explicit workspace |
| `lib/screens/entry_form.dart` | links/all, save/delete, bill attachment file access | Scope entry, link and attachment operations; bind creator and account from trusted context |
| `lib/screens/dues_screen.dart` | unpaid dues, save dues | Scope due list and all due mutations |
| `lib/screens/financial_accounts_screen.dart` | list/save/archive financial accounts | Enforce workspace membership and account visibility |
| `lib/screens/statement_screen.dart` | all entries/links, import plan/apply, due creation, link matching/undo | Scope candidate selection, import validation, matching and atomic linked writes |
| `lib/screens/sms_screen.dart` | all IDs/entries/links, imported entry batches and dues; SMS settings/audit | Keep raw SMS parsing/settings device-local; scope only reviewed financial records written to ledger |
| `lib/screens/complete_modules.dart` | all entries, delete and derived views | Scope records before rendering, calculations or mutation |
| `lib/screens/feature_screens.dart` | all entries for feature summaries | Scope every derived total, insight and list |
| `lib/reminders.dart` | unpaid dues | Reminder scheduling must use the active authorised workspace and avoid cross-workspace notification leakage |
| `lib/main.dart`, `lib/screens/app_shell.dart` | open and pass the raw Store to screens | Replace raw Store exposure with an authenticated session/repository facade; screens must not receive unrestricted database access |

### Migration sequencing implication

This inventory shows that workspace enforcement is cross-cutting, not a single-screen change. A partial migration that scopes only the main transaction list would still leave possible cross-workspace disclosure through dashboard totals, reminders, statement matching, SMS imports, debt/tax/feature calculations, attachments, and backup/restore.

The implementation should therefore introduce a scoped repository/session interface and migrate all listed call sites as one controlled feature boundary. During the transition, shared-workspace mode remains disabled. Existing personal mode must retain its current behaviour through an explicit personal-workspace context, not through a global unscoped fallback.
