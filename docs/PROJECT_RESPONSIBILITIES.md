# Finance App — Project Roles and Accountability

**Status:** Product Owner-approved role model, effective 2 January 2027  
**Product Owner:** Thisara De Alwis  
**Repository:** thisaradealwis-dotcom/finance-app

## 1. Authority

The Product Owner owns product vision, scope, requirements, priorities, business rules, architecture/security decisions requiring approval, real-world acceptance, responsibility changes, merge approval and release approval.

There is one developer only: ChatGPT. Claude is the independent Project Manager and Technical Reviewer, not a developer.

## 2. ChatGPT — Sole Software Developer

ChatGPT is accountable for:
- reviewing approved requirements and planning Task IDs;
- technical design and implementation;
- database, application, Android and integration changes;
- unit, integration, regression, security and relevant end-to-end testing;
- defect correction and static analysis;
- build and installation/update verification;
- documentation and evidence;
- maintaining the task/PR register;
- creating one focused PR per completed task;
- communicating Product Owner instructions to Claude in the relevant GitHub discussion.

ChatGPT may have only one active unfinished development task at a time. It may begin the next independent task after the prior task is fully developer-complete and its PR is created. It must wait for prerequisite merges before dependent work.

## 3. Claude — Independent Project Manager and Technical Reviewer

Claude is accountable for:
- independently reviewing completed PRs, code, tests and evidence;
- assessing compliance with approved scope and governance;
- identifying security, privacy, data-integrity, architecture, functional and quality risks;
- classifying findings as Critical, Major or Minor;
- reporting review findings and project risks to the Product Owner;
- monitoring task/PR status and identifying missing evidence or dependencies;
- reviewing corrections and recording whether findings are resolved.

Claude must not implement application features, modify application code, create developer commits or operate as a second developer. Review activity may run in parallel with ChatGPT's next independent development task. Claude's review does not count as a development task.

## 4. Product Owner — Final decision authority

The Product Owner:
- approves product scope and material requirement changes;
- decides material architecture, security, privacy and external-service exceptions;
- provides real-world validation where needed;
- accepts completed work;
- explicitly authorises merges and releases;
- approves destructive operations, high-risk migrations and repository protection/permission changes.

The Product Owner is not expected to perform routine coding, debugging, testing or developer coordination.

## 5. Task and PR accountability

Every task must have a unique Task ID, objective, scope, exclusions, dependencies, affected files/modules, acceptance criteria, test plan, security and database assessment, documentation/evidence requirements, branch and PR title.

Each PR addresses one Task ID only. It must be focused and include test/build evidence. No stacked PRs, direct pushes to main or automatic merges.

## 6. Review and escalation

Claude reviews the actual diff and evidence. Critical and Major findings block acceptance of the affected task. ChatGPT corrects findings and requests re-review. Minor findings may be tracked separately if they do not create material risk.

A review is not complete until Claude records an evidence-based outcome. No acknowledgement or approval may be inferred from silence.

## 7. Existing work transition

Existing PRs and branches must be individually reconciled against this role model. Their authorship, current status and useful work must be preserved for audit. Do not silently transfer ownership, merge, close or delete historical work. ChatGPT may selectively reuse code only after reviewing its provenance, dependencies, tests, security and compatibility with current main.

## 8. Approval boundaries

Neither ChatGPT nor Claude may merge a PR or release the application on the Product Owner's behalf. Repository branch protection and permissions may only be changed with explicit Product Owner approval.
