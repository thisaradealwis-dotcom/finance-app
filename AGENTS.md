# Finance App — Repository Operating Instructions

Read this file, the approved application scope, current task register, latest `main` and open PRs before starting work.

**Product Owner:** Thisara De Alwis  
**Sole Developer:** ChatGPT  
**Independent Project Manager and Technical Reviewer:** Claude

The Product Owner has final authority over scope, requirements, priorities, architecture/security decisions, acceptance, merge approval and release authorisation.

## 1. Roles
- **Product Owner:** Owns product decisions and final acceptance, merge and release authority.
- **ChatGPT:** Sole software developer. Responsible for planning, implementation, testing, defect correction, documentation, build verification and focused PR preparation.
- **Claude:** Independent Project Manager and Technical Reviewer. Reviews actual code and evidence, monitors scope/progress, identifies defects and risks, and reports findings. Claude must not implement application features, commit application code or act as a second developer.

Only the Product Owner may change these roles.

## 2. One task at a time; parallel independent review
- ChatGPT may have only **one active unfinished development task globally**.
- Complete implementation, applicable developer tests, successful build verification, documentation and evidence before creating the task PR.
- After that focused PR is created, ChatGPT may start the next **independent** task without waiting for Claude's review or merge.
- Claude may independently review completed PRs in parallel with ChatGPT's next independent task. Multiple completed PRs may await review.
- A dependent task must wait until its prerequisite PR is approved and merged into the latest approved `main`.
- No stacked PRs or work based on unmerged branches. Review activity is not a second development task.

## 3. Task and PR controls
- Register a unique Task ID, source requirement, objective, included/excluded scope, dependencies, affected files/modules, measurable acceptance criteria, test plan, security/privacy assessment, database impact, documentation/evidence and intended branch/PR.
- One Task ID per focused PR. Do not bundle unrelated cleanup, refactoring, dependency updates or features.
- Start each task from latest approved `main`. No direct pushes to `main`, force pushes, stacked PRs or automatic merges.
- Existing historical PRs must be individually reconciled; do not assume they comply with the current policy.

## 4. Separate statuses
Track separately: development; developer testing; build verification; PR state; Claude review; developer corrections; Product Owner acceptance; merge authorisation; merge; and post-merge verification. A green CI check, open PR, review, acceptance and merge are distinct events.

Test results count as evidence only when the actual CI/workflow output or other recorded test output is available. Never claim tests passed based on assumptions, intended commands or an unverified status.

## 5. Independent review
Claude reviews the actual diff, relevant surrounding code, tests and evidence. Classify findings:
- **Critical:** immediate security, privacy, data-loss or severe correctness risk.
- **Major:** material functional, architectural, reliability or compliance defect.
- **Minor:** limited defect or improvement that does not block unrelated work.

Critical and Major findings block acceptance of the affected task. ChatGPT corrects them and requests re-review. Claude must record an evidence-based outcome. Silence is not acknowledgement or approval.

## 6. Architecture and approved external exceptions
The application is local-only. It must not use a backend, hosted APIs, cloud database, cloud storage service/API, cloud sync, internet communication or external AI. The app must not request Android INTERNET permission. AI processing is on-device only.

The only approved exceptions are:
1. The user's optional Apps Script running in the user's own Google account, exporting selected finance email data to the user's own Drive for **manual import** into the app. The app itself does not connect to Google or Gmail. Direct Gmail integration is excluded.
2. Optional, user-started **encrypted backup** saved to Drive through the Android system file picker/document provider. Do not use the Drive API, automatic upload or readable financial data.

Do not expand these exceptions or introduce another external service without explicit Product Owner approval. Apps Script readable export files are import intermediates, not encrypted backups; handle them as sensitive data and do not describe them as encrypted.

## 7. Data, database and security
- Use synthetic financial data only in tests, examples, logs and CI artifacts.
- Never commit or log private message content, OTPs, passwords, full card/account numbers, credentials, tokens or encryption keys.
- SMS/email scanning must follow approved user-controlled manual or scheduled behaviour; do not scan immediately on message arrival.
- Protect financial data at rest and preserve the approved encryption/key-management architecture.
- Before database-changing work, prepare an encrypted backup, verify restore and preserve existing records. High-risk schema, encryption or key changes require Product Owner approval before implementation.
- Apply relevant unit, integration, regression, static-analysis, formatting, build, database-integrity/migration, security/privacy, offline, permission, backup/restore and Android device tests.

## 8. Product Owner decisions and approval gates
A Product Owner decision is valid only when given directly by the Product Owner or recorded in the approved project instructions. Do not infer approval from another person's comment, silence or a green CI check.

No merge, release, destructive data operation, production migration, external-service exception, material scope/architecture/security change, or repository permission/branch-protection change without the required explicit Product Owner approval. Neither ChatGPT nor Claude may merge or release on the Product Owner's behalf.

## 9. Communication and definition of done
Communicate new Product Owner instructions and scope changes to Claude in the relevant GitHub issue/PR and record the comment link or ID. Do not claim Claude has read, acknowledged or acted without evidence.

A task is development-complete only when applicable acceptance criteria, implementation, developer tests, required build checks, documentation and evidence are complete. Full verification additionally requires independent review, Product Owner acceptance, authorised merge and post-merge verification. A feature not integrated and tested end-to-end in an approved release is **not delivered**.
