# Workspace access-control domain — initial implementation

## Scope

This change introduces pure Dart domain models and policy checks for the
personal/team workspace access rules. It does not implement database
persistence, invitation delivery, cryptographic identity verification,
workspace-key distribution, Drive synchronisation, audit storage or UI.
Those components must use this policy as a boundary and must not treat it as
a substitute for cryptographic authentication.

No financial records or keys are created or changed by this module.

## Model

- A personal workspace has exactly one active owner.
- A shared workspace has exactly one active owner and may have admins,
  members and read-only members.
- Every member has a unique local member ID and an opaque principal digest.
- Account visibility for non-owners is an explicit allow-list. An empty list
  grants access to no accounts. Owners can administer all accounts in their
  workspace.
- Membership is revoked by marking it inactive; inactive members receive no
  access through the policy.
- Invitations bind to a recipient principal digest, a workspace, a role and
  an expiry window. They contain no raw invite token or encryption key.

## Role rules

| Capability | Owner | Admin | Member | Read-only |
|---|---:|---:|---:|---:|
| View workspace and permitted accounts | Yes | Yes | Yes | Yes |
| Create records in permitted accounts | Yes | Yes | Yes | No |
| Edit/delete own records | Yes | Yes | Yes | No |
| Edit/delete other members' records | Yes | Yes | No | No |
| Invite admin | Yes | No | No | No |
| Invite member/read-only | Yes | Yes | No | No |
| Change roles | Yes | Limited | No | No |
| Revoke members | Yes | Limited | No | No |
| Manage workspace settings | Yes | No | No | No |
| Export workspace | Yes | Yes | No | No |

Admins cannot change or revoke the owner or another admin, cannot grant admin
or owner roles, and cannot change ownership. Only the owner can manage
workspace-level settings. Ownership transfer is deliberately not included in
this first policy.

## Invitation acceptance

Acceptance requires all of the following:
- The workspace is shared.
- The invitation is pending and not expired.
- The recipient principal digest matches exactly.
- The invitation names the same workspace.
- The inviter is still active and still has authority to invite that role.
- The recipient is not already an active member.

An invitation cannot grant the owner role. A transport layer must deliver a
single-use invitation secret securely and persist only a digest; this module
does not implement that transport or prove the identity behind a digest.

## Security integration requirements

Before this policy is used by production screens or storage:
1. Resolve the authenticated local principal from the verified device identity;
   never accept a caller-supplied member ID as proof of identity.
2. Enforce permissions inside the database/repository boundary, not only by
   hiding UI controls.
3. Bind every record and attachment to exactly one workspace and account.
4. Encrypt each workspace with an independent random workspace key; store
   only authenticated key envelopes and opaque references in metadata.
5. Verify invitation authenticity and recipient identity before acceptance.
6. On revocation, block future reads/writes/sync for that principal and rotate
   the workspace key. Previously decrypted or copied data cannot be remotely
   erased.
7. Audit membership, role, visibility, invitation and revocation changes
   without logging financial record contents or key material.

## Test coverage

The unit tests cover workspace invariants, account allow-lists, owner/admin/
member/read-only permissions, revoked membership, role hierarchy, invitation
recipient/workspace/time validation, replay prevention and personal-workspace
isolation.

This is an initial access-control domain layer, not a complete multi-device
sharing feature. Persistence, cryptographic enrolment, Drive delta sync,
conflict resolution, revocation/key rotation and end-to-end tests remain
outstanding.
