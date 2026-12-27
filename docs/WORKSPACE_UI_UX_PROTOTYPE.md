# Workspace UI/UX prototype

## Current status
- Local personal workspace schema and legacy-record migration: implemented.
- Membership, device and account-visibility schema: foundation implemented.
- Workspace-scoped repository enforcement: not implemented.
- Family workspace creation and invitations: disabled.
- Google Drive sync and automatic cloud backup: not implemented.

## User experience
More -> Workspace & sharing shows the personal workspace, locked family
workspace, overview, member roles, device status and a visible implementation
roadmap. Family operations remain locked until isolation tests pass.

## Roles
OWNER: full control. ADMIN: manage members/settings but cannot transfer or
delete the owner. MEMBER: read/write permitted shared records. READ_ONLY:
view permitted shared records. Per-account visibility is an additional check.

## Safety boundary
Stage 1 does not itself provide data isolation. Every legacy repository still
requires workspace-scoped access enforcement before a family workspace can be
created or joined. No personal records are moved into a family workspace.
