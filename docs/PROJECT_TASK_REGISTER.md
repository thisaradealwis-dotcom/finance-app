# Finance App — Master Development Task and PR Register

**Snapshot:** 2 January 2027  
**Product Owner:** Thisara De Alwis  
**Sole Developer:** ChatGPT  
**Independent PM/Reviewer:** Claude  
**Authority:** Status tracking only. This register does not authorise merges, destructive operations or releases.

## 1. Governance baseline

| Item | Current state | Required action |
|---|---|---|
| Product Owner authority | Established | Preserve |
| ChatGPT sole developer | Corrected in GOV-001 branch; awaiting independent review and PO acceptance | Review PR #71 |
| Claude independent PM/reviewer | Corrected in GOV-001 branch; awaiting independent review and PO acceptance | Review PR #71 |
| One unfinished development task globally | Explicitly documented in GOV-001 branch | Review PR #71 |
| Parallel independent PR review | Explicitly documented in GOV-001 branch | Review PR #71 |
| Task IDs and acceptance criteria | Required fields and template added in GOV-001 branch | Review PR #71 |
| One task per PR | Explicit rule and PR template added; historical PRs still require reconciliation | Review PR #71 and reconcile legacy PRs |
| Separate delivery statuses | Separate fields defined in GOV-001 branch | Review PR #71 |
| Main branch protection | Previously found disabled; not changed | Obtain explicit PO approval before configuration |

## 2. Active and historical PR reconciliation

The following is a repository snapshot checked 2 January 2027. Refresh CI, reviews, head commits and diffs before taking action. PR #71 is the current governance correction PR.

| PR | Subject | State at snapshot | Assessment / next action |
|---|---|---|---|
| #63 | Move Core files into lib/core (no behaviour change) | Open | Mixed-scope changes were identified in the prior audit; latest reported emulator smoke test failed. Preserve unchanged pending review and reconciliation. Do not merge as-is. |
| #68 | Remove unused code, prototypes and out-of-date documents | Open | Broad cleanup deletes governance and technical docs and overlaps workflow changes. Do not merge unchanged. Review each deletion and restore/replace required authoritative documents. |
| #69 | Dependabot: actions/checkout | Open | Dependency PR overlaps workflow removal in #68. Recheck whether target workflow remains in main and rerun CI. |
| #70 | Dependabot: actions/download-artifact | Open | Dependency PR overlaps build workflow changes in #68. Recheck workflow compatibility and CI. |
| #71 | GOV-001: align repository governance with sole-developer model | Open | ChatGPT governance-only PR. Contains four documentation/template files. Await CI and Claude's independent review; no merge authorised. |

Historical closed/merged PRs are not automatically approved for reuse. Inspect their diffs, tests, dependencies and compatibility before selectively salvaging code. Do not merge, close, delete or transfer existing PRs without Product Owner authorisation.

## 3. Current development task

| Task ID | Task | Owner | Branch / PR | Development status | Developer tests | Claude review | PO acceptance | Merge | Next action |
|---|---|---|---|---|---|---|---|---|---|
| GOV-001 | Correct repository governance and delivery controls | ChatGPT | governance/sole-developer-parallel-review / [PR #71](https://github.com/thisaradealwis-dotcom/finance-app/pull/71) | Development Complete (documentation changes committed) | Documentation review pending; no app runtime tests applicable | Pending | Pending | Not authorised | Verify CI and review findings; then request PO acceptance |

## 4. Mandatory task status model

Track each field separately; do not infer one from another.

- **Development:** Not Started / In Development / Development Complete
- **Developer testing:** Not Started / In Progress / Passed / Failed
- **Build verification:** Not Started / In Progress / Passed / Failed
- **PR:** Not Created / Open / Draft / Closed / Merged
- **Claude review:** Not Requested / Pending / In Progress / Changes Requested / Passed
- **Developer corrections:** Not Required / Pending / In Progress / Complete
- **Product Owner acceptance:** Pending / Accepted / Rejected
- **Merge authorisation:** Not Requested / Pending / Approved / Declined
- **Merge:** Not Merged / Merged
- **Post-merge verification:** Pending / In Progress / Passed / Failed

## 5. Task registration template

Every new task must record:
1. Task ID and title.
2. Source requirement and objective.
3. Included scope and explicit exclusions.
4. Dependencies and prerequisite PRs.
5. Affected files, modules and interfaces.
6. Measurable acceptance criteria.
7. Developer test plan and required build checks.
8. Security/privacy/data-handling assessment.
9. Database/migration assessment.
10. Documentation and evidence deliverables.
11. Branch and intended PR title.
12. Current separate statuses, blocker and next action.

## 6. Development and review operating rules

- ChatGPT has one active unfinished development task globally.
- ChatGPT completes implementation, applicable developer tests, successful build verification, documentation and evidence before creating the task PR.
- After the PR is created, ChatGPT may start the next independent task without waiting for Claude's review or merge.
- Claude reviews completed PRs independently and may do so in parallel with the next independent development task.
- Dependent tasks wait for prerequisite PR merge and latest approved main.
- One Task ID per PR. No stacked PRs, direct pushes to main or automatic merges.
- Critical/Major review findings block acceptance of the affected task.
- No merge, release, destructive operation or repository protection change without explicit Product Owner approval.

## 7. Security and scope blockers carried forward

The prior repository audit identified potential release-blocking gaps requiring dedicated tasks and evidence:
- SMS staging data written to an ordinary SQLite database rather than protected storage.
- Backup export path producing readable JSON rather than the scope-required encrypted backup.
- Incomplete key recovery/rotation and device migration story.
- Core/feature module dependency boundary not fully enforced.
- Accounting PRs #66/#67 closed unmerged; inspect before reuse and establish one canonical ledger.
- Bill OCR full app workflow not proven complete.
- Local AI, price comparison, family local-device sharing and complete backup/restore remain incomplete or unverified.
- Combined approved scope includes previously deferred V2 capabilities; do not reintroduce a V1/V2 deferral.

These are audit findings, not completed task definitions. Each must be inspected against current main and converted into a properly scoped Task ID with dependencies and acceptance criteria before implementation.

## 8. Email integration sequencing

The Product Owner previously approved both Apps Script and direct Gmail methods as user-selectable, with Apps Script exporter → user-accessible Drive PDF attachments → manual app import → local processing/reconciliation → end-to-end testing first. Direct Gmail integration follows after the Apps Script flow is accepted. No Gmail password may be stored in source or logs. Drive export data handling must be reviewed; readable financial exports are not equivalent to encrypted backup and must not be described as secure ciphertext.

## 9. Release gate

Release requires all approved combined-scope tasks implemented and integrated, developer tests and required CI passed, independent review complete, Critical/Major findings resolved, Product Owner acceptance, explicit merge/release authorisation, and final regression/security/privacy, backup/restore, offline and Android device verification. No feature may be labelled delivered solely because code or a PR exists.
