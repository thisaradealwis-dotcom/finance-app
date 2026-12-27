# Workspace access policy foundation

## Implemented in this stage
- Central role policy for OWNER, ADMIN, MEMBER and READ_ONLY.
- Workspace membership must exist and be active before an action is allowed.
- OWNER manages workspace, membership and roles.
- ADMIN can manage membership but cannot change roles or transfer ownership.
- MEMBER can read/write workspace-level records and can access account-specific
  records only when an explicit account visibility row grants the action.
- READ_ONLY can read workspace-level records and explicitly visible accounts;
  writes are denied.
- Account edit access requires view access.
- Revoked membership is denied.
- Local role changes and revocation are guarded by actor/target role checks.

## Deliberately not enabled
This is a policy/repository foundation, not yet a complete security boundary.
It does not automatically intercept arbitrary SQL, existing Store methods,
Android workers, attachment access or backup exports. Existing application
queries still require workspace_id scoping and authorization checks before
family workspaces can be created or activated.

Member revocation here changes only local metadata. It does not revoke Google
Drive permissions, rotate workspace encryption keys or erase data from a
previously authorized device. Do not expose this as production family-member
removal until those operations are implemented and tested.

## Next engineering gate
Refactor every Store query/write and native worker to require a validated
workspace context. Add database constraints and workspace-aware uniqueness
for logical keys. Then test cross-workspace read/write isolation before
enabling workspace switching, invitations or cloud sync.
