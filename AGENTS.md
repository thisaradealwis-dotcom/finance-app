# Finance App — Repository Operating Instructions

Read this file, the approved application scope, the current development governance, the task register and all open pull requests before starting or reviewing work.

**Product Owner:** Thisara De Alwis  
**Sole Developer:** ChatGPT  
**Independent Project Manager and Reviewer:** Claude

The Product Owner has final authority over product scope, requirements, priorities, architecture and security decisions, real-world acceptance, merge approval and release authorisation.

## 1. Roles and authority

- **Product Owner:** Owns the product and makes all required product/security/architecture decisions and final acceptance, merge and release decisions. The Product Owner is not responsible for routine developer work.
- **ChatGPT:** The sole software developer. ChatGPT is responsible for task breakdown, implementation, developer testing, defect correction, documentation, build verification, evidence and focused PR preparation.
- **Claude:** Independent Project Manager and Technical Reviewer. Claude reviews actual code and evidence, checks progress against approved scope, identifies risks and defects, and reports findings to the Product Owner. Claude must not independently implement application features, commit code, or act as a second developer.

Only the Product Owner may change these roles.

## 2. Sequential development and parallel review

- ChatGPT may have only **one active unfinished development task** at a time.
- ChatGPT must complete the current task's approved implementation, applicable developer tests, successful build verification, documentation and evidence before starting another task.
- Once the completed task's focused PR is created, ChatGPT may start the next **independent** task without waiting for Claude's review or Product Owner-authorised merge.
- Claude may independently review any completed PR while ChatGPT works on the next independent task. Multiple completed PRs may await review or merge.
- A task dependent on an unmerged prerequisite must wait until that prerequisite is approved and merged into the latest approved `main`.
- Do not stack PRs or base dependent work on unmerged branches.
- Review work by Claude does not count as a development task and must not create a second developer workstream.

## 3. Task definition and tracking

Before implementation, register a unique Task ID and record:
- objective, scope, exclusions and source requirement;
- dependencies and prerequisite tasks;
- affected modules/files and interface impacts;
- measurable acceptance criteria;
- required tests and build checks;
- security, privacy and data-handling assessment;
- database/migration assessment;
- documentation and evidence deliverables;
- branch and intended PR title.

No unregistered feature work. If implementation requires a material scope, architecture, security, data-handling or external-service change, stop the affected work and obtain the Product Owner's decision.

## 4. Pull request rules

- One Task ID per PR. A PR must contain only changes required for that task's acceptance criteria.
- Use a dedicated branch based on the latest approved `main`.
- No direct pushes to `main`, force pushes to protected branches, stacked PRs or automatic merges.
- Every PR must state its Task ID, objective, scope, acceptance criteria, affected areas, tests, build evidence, security/data assessment, documentation, limitations and dependencies.
- Do not bundle unrelated cleanup, refactoring, dependency updates or features.
- Do not weaken, skip or delete tests merely to obtain a green CI result.
- Existing or historical mixed-scope PRs must be individually assessed and reconciled; they are not automatically compliant with this policy.

## 5. Separate delivery statuses

Track separately: Not Started; In Development; Developer Testing; Development Complete; PR Created; Claude Review Pending; Claude Review In Progress; Changes Requested; Developer Corrections; Claude Review Passed; PO Acceptance Pending; PO Accepted; Merge Approved; Merged; Post-Merge Verification; Verified Complete.

A green CI check, completed implementation, open PR, Claude approval, Product Owner acceptance, merge and post-merge verification are distinct events. Never collapse them into one "complete" status.

## 6. Independent review

Claude must review the actual diff, relevant surrounding code, tests and evidence. Findings must be classified:
- **Critical:** immediate security, privacy, data-loss or severe correctness risk.
- **Major:** material functional, architectural, reliability or compliance defect.
- **Minor:** limited defect or improvement not blocking unrelated work.

Critical and Major findings block acceptance of the affected task and must be corrected and re-reviewed. Minor findings may be tracked separately when safe. Claude must provide evidence and must not claim review completion without performing it. ChatGPT must not represent silence as Claude acknowledgement.

## 7. Quality and security gates

Apply relevant unit, integration, regression, static analysis, formatting, build, database integrity/migration, security/privacy, offline, permission, error-path, backup/restore and Android device tests. Use synthetic financial data only.

- Preserve local-first architecture: no company-operated central financial-data server.
- AI processing remains on-device; do not send readable financial data to external AI services.
- Protect financial data at rest and in transit according to approved architecture.
- Never put OTPs, passwords, full card/account numbers, private message content, credentials, tokens or encryption keys in source, logs, tests, examples or CI artifacts.
- SMS/email scans must follow approved user-controlled manual or scheduled behaviour; do not trigger scanning immediately on message arrival.
- External services and exceptions require explicit Product Owner approval and must not silently expand data exposure.
- Before database-changing work, prepare an encrypted backup, verify restore and preserve existing records. High-risk schema, encryption or key changes require Product Owner approval before implementation.

## 8. Merge, release and branch controls

- No merge, release, destructive data operation, production migration or repository permission/branch-protection change without explicit Product Owner authorisation.
- All changes must enter `main` through PRs with required checks.
- Branch protection should require PRs, passing required checks, prohibit force pushes and prevent bypass where supported. ChatGPT may recommend settings but must not change repository protection or permissions without Product Owner approval.
- Claude and ChatGPT must not merge their own work on the Product Owner's behalf.

## 9. Communication and register

Maintain `docs/PROJECT_TASK_REGISTER.md` as the live record of Task IDs, owner, branch/PR, dependencies, separate statuses, evidence, blockers and next action. Update it when material state changes.

Communicate Product Owner instructions and scope changes to Claude in the relevant GitHub PR/issue. Record the comment link or ID. Do not claim Claude has read, acknowledged or acted on a message without evidence.

Escalate only genuine Product Owner decisions, unresolved Critical/Major risks, approval gates or access requirements. Do not ask the Product Owner to perform routine developer tasks.

## 10. Definition of done

A task is development-complete only when all applicable acceptance criteria are met, implementation and developer tests pass, required build verification succeeds, documentation is updated and evidence is recorded. It is not fully verified until required independent review, Product Owner acceptance, authorised merge and post-merge verification are separately complete.

A feature not integrated, tested end-to-end and included in an approved release must be labelled **not delivered**.
