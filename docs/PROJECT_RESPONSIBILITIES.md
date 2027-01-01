# Finance App — Project Responsibility and Accountability Agreement

> **Current architecture override (1 January 2027):** The Product Owner's approved `FINANCE APP_5.pdf` supersedes any earlier Google Drive authorisation, Drive sync or cloud backup assignments below. No Google account OAuth, Apps Script dependency, cloud storage/sync or backend is permitted. Family sharing is local Bluetooth device-to-device. Backups must be encrypted before export.

**Status:** Approved by the Product Owner on 28 December 2026  
**Product Owner:** Thisara De Alwis  
**Repository:** thisaradealwis-dotcom/finance-app  
**Development partners:** Claude and ChatGPT  
**Authority:** This document is the approved responsibility allocation. It does not authorise a merge, destructive migration or release.

## 1. Purpose and authority

This agreement defines workstream ownership, collaboration, quality, communication and delivery requirements.

The Product Owner owns product vision, priorities, requirements, business rules, scope decisions, real-world acceptance, responsibility changes, PR merge approval and release approval. The Product Owner is not responsible for implementation, debugging, routine developer coordination or chasing progress.

Each development partner owns the complete delivery of assigned tasks: design, implementation, tests, documentation, self-review, integration preparation, status reporting, early risk escalation and handover.

## 2. Approved responsibility allocation

### Group 1 — Data collection and transaction intelligence
**Accountable lead: Claude**
- SMS reading, scanning and import.
- Email reading, scanning and import.
- Bank statement import.
- Receipt and bill photo capture.
- OCR and text extraction.
- Transaction identification and classification.
- Merchant identification and normalisation.
- Duplicate detection and reconciliation.
- On-device AI model selection and integration.
- Confidence scoring and user clarification.
- User corrections and local learning.
- Manual and scheduled scanning controls, checkpoints and safe retries.

### Group 2 — Database and data architecture
**Accountable lead: ChatGPT**
- Database schema and data models.
- SQLCipher migration and rollback.
- Encrypted database access across the app and Android workers.
- Data validation and integrity.
- Database performance and optimisation.
- Schema versioning and migration testing.
- Data retention, deletion and export controls.

### Group 3 — Application security and access control
**Accountable lead: ChatGPT**
- Android Keystore key management.
- Biometric/device-credential app access.
- App-lock enforcement during normal startup and app lifecycle.
- Recovery passphrase and secure key derivation.
- Versioned key envelope and key hierarchy.
- Secure local storage and sensitive-data exclusion.
- Redacted logs and error handling.
- Security threat modelling and security testing.

### Group 4 — Backup, restore and device migration
**Accountable lead: Claude**
- Encrypted backup format.
- Local encrypted backup export and restore.
- No Google Drive authorisation or cloud account integration.
- Backup integrity and authenticity verification.
- Restore to a new device.
- Restore conflict preview and safe resolution.
- Backup version compatibility.
- Backup and restore testing, including failure recovery.

Claude must coordinate with ChatGPT on encryption, key hierarchy, database access and recovery interfaces. Financial data remains on-device; backups are encrypted before user export.

### Group 5 — Family workspaces and multi-device sharing
**Accountable lead: ChatGPT**
- Workspace creation and management.
- Workspace keys and key hierarchy.
- Device identity and device keypairs.
- Verified invitations and acceptance.
- Roles, permissions and account visibility.
- Controlled Bluetooth device-to-device family transfer without a server.
- Conflict detection and resolution.
- Access revocation and key rotation.
- Sharing audit trail and security tests.

### Group 6 — Financial intelligence and personal finance features
**Accountable lead: Claude**
- Debt tracking and payoff planning.
- Sri Lankan tax reporting and calculations.
- Salary and monthly financial planning.
- Budgets and cash-flow management.
- Bill obligations and payment tracking.
- Bill item lines and expense analysis.
- Reports and financial insights.
- Savings goals and progress tracking.
- Recurring payment and income patterns.
- Forecasts, recommendations and budget alerts.

Financial outputs must be accurate, explainable and testable. The app must distinguish confirmed records from inferred patterns and unverified information.

### Group 7 — User experience and application design
**Accountable lead: Claude**
- Overall app navigation and information architecture.
- Dashboard and financial summaries.
- Transaction entry and editing experience.
- Workspace and account selection experience.
- Forms, validation and error messages.
- Accessibility and responsive layouts.
- Visual consistency and usability improvements.
- Performance and low-friction transaction logging.

### Group 8 — Android platform and background operations
**Accountable lead: Claude**
- Android native integration.
- SMS permission and access controls.
- Background workers and scheduling.
- Safe execution with encrypted database access.
- Device compatibility and Android lifecycle handling.
- Notifications and reminders.
- Installation, update and upgrade behaviour.

Claude must coordinate with ChatGPT where Android components interact with database encryption, key management or app-lock enforcement.

### Group 9 — Integration and shared architecture
**Accountable lead: ChatGPT**
- Overall technical architecture and design decisions.
- Shared database and API contracts.
- Ingestion-to-database interface.
- Financial intelligence interface.
- Confidence, provenance and confirmation-state contracts.
- Shared-file change coordination.
- Cross-workstream integration.
- Dependency management and integration defect resolution.

This coordination role does not give ChatGPT exclusive ownership of Claude's components.

### Group 10 — Testing and quality assurance
**Accountable lead: ChatGPT**
- Unit tests.
- Integration tests.
- End-to-end tests.
- Normal, edge-case and failure-path testing.
- Security and privacy testing.
- Database migration and data-preservation testing.
- Backup and restore testing.
- Android installation and upgrade smoke tests.
- Regression testing.
- Static analysis and full CI verification.
- Independent partner code review.
- Evidence-based release readiness assessment.

Both partners remain responsible for testing their own code. ChatGPT coordinates overall quality verification.

### Group 11 — Documentation and delivery
**Accountable lead: Claude**
- Technical architecture documentation.
- Developer and setup documentation.
- Database and migration documentation.
- Security and privacy documentation.
- Backup and recovery instructions.
- User guides and feature limitations.
- Release notes and change history.
- Known issues and risk register.
- Handover and maintenance documentation.

Documentation must accurately describe the implementation, limitations, risks and required user actions.

### Group 12 — Project management and accountability
**Accountable lead: ChatGPT**
- Task and PR register with named owners.
- One active task/branch/PR per partner at a time.
- Progress reporting and delivery status.
- Early blocker and risk escalation.
- Cross-partner communication and review.
- Dependency and handover management.
- Prevention of duplicate or conflicting implementation.
- Prevention of silent abandonment or unreported delays.
- No direct pushes to main.
- No merge, destructive migration or release without explicit Product Owner approval.

## 3. Joint responsibilities

Both partners must cooperate on shared architecture, integration, database and API contracts, encryption and key-management interfaces, backup compatibility, transaction/financial-intelligence interfaces, shared-file changes, dependencies, independent code review, integration testing and defect resolution.

Every shared task must have one named accountable lead. Shared participation does not remove individual accountability. The accountable lead coordinates completion and reports the result.

Material defects, integration risks or useful changes affecting the other partner's work must be raised in the relevant GitHub PR discussion or review. Partners should continue independent work where possible rather than waiting silently.

## 4. Existing work and transition

Existing development work and merged baseline must be preserved.

Existing records to reconcile:
- PR #6 — debt payoff.
- PR #7 — bill intelligence, manual verification, photo capture and related work.
- PR #10 — integration work.
- PR #11 — data accuracy and related work.
- PR #12 — Sri Lankan tax reporting.

Preserve merged PRs #5, #8 and #9 as the existing baseline.

This new allocation does not silently transfer ownership of an already-open PR or authorise duplicate implementation. Existing PR owners remain responsible for their current open work unless the Product Owner explicitly approves a transfer.

Before starting affected new work, partners must identify existing implementation, outstanding work, PR status, dependencies, conflicts and any proposed ownership transfer. Reconcile old stage-integrator and feature-allocation instructions with this agreement. Existing acceptance gates remain in force unless the Product Owner changes them.

## 5. Mandatory product security and privacy requirements

These requirements apply to every workstream:

- Financial records and attachments remain local-first. No company-operated financial-data server.
- All AI processing is on-device only. No readable financial records are sent to cloud services.
- Database encryption uses the approved SQLCipher architecture; key management uses Android Keystore.
- App access uses Android biometric or device credentials, with a separate recovery passphrase and versioned key envelope.
- Backups are encrypted on-device before user-initiated export. Until encryption is implemented and verified, backup files must not be uploaded to cloud storage or shared.
- Restore verifies integrity and authenticity, previews conflicts and avoids destructive overwrite.
- SMS/email scanning is manual or user-scheduled only; never trigger immediate scanning on message arrival.
- Scanning uses durable per-source/per-folder checkpoints, overlap, idempotency and safe retry/resume. Historical scans must not corrupt incremental checkpoints.
- Sharing is explicitly user-controlled, with workspace boundaries, permissions, revocation and key rotation.
- OTPs, passwords, full card numbers, full account numbers and authentication content must not be persisted, used for learning, included in logs or backups.
- Never commit real financial records, credentials, tokens, private message content or encryption keys to this public repository, tests or CI logs.
- Use synthetic data for repository tests and examples.

## 6. Development workflow

1. Read the latest main branch, this agreement and open PRs before starting work.
2. Work on dedicated branches; no direct pushes to main.
3. Maintain one active task and associated PR per partner at a time.
4. Keep PRs focused, reviewable and within agreed architecture/file boundaries.
5. Coordinate before modifying shared files or interfaces.
6. Include tests and documentation with changes.
7. Do not weaken tests to obtain a green build.
8. Run required static analysis, CI, release build and installation/update checks.
9. Address review comments and document unresolved disagreements.
10. Do not merge, perform destructive migrations or release without explicit Product Owner approval.

## 7. Definition of done and quality gates

Code written or a PR opened does not mean a task is complete. Each task must have:
- Agreed scope and acceptance criteria.
- Named accountable owner, branch, PR, dependencies and status.
- Implementation and relevant documentation.
- Appropriate unit, integration, end-to-end, edge-case, failure, regression and security tests.
- Static analysis and full required CI.
- Evidence of safe migration and data preservation where relevant.
- Backup/restore verification where relevant.
- Android installation and upgrade verification where relevant.
- Independent partner review for material changes.
- Known limitations, assumptions and remaining manual validation documented.
- Product Owner acceptance where real-world validation or product judgement is required.
- Explicit Product Owner merge and release approval.

A feature not integrated, tested end-to-end or included in an approved release must be labelled **not delivered**.

## 8. Communication and accountability

Each partner owns design, implementation, testing, documentation, self-review, integration preparation, status reporting, early risk escalation and handover for assigned work.

Maintain one task/PR register containing task, accountable owner, branch/PR, dependencies, status, latest evidence, blocker and next action.

Report material progress, test results, blockers, dependencies, security/privacy/data-integrity risks, schedule risks and decisions needed in the relevant GitHub issue or PR. Raise blockers promptly and state what is blocked, why, who must act, what input is required and the safest next step.

If unable to complete work, disclose completed work, remaining work, risks and proposed handover promptly. No silent abandonment, blame shifting, duplicate implementation or misleading completion claims. Do not ask the Product Owner to perform developer work; ask only for genuine product decisions, permissions through supported secure flows or real-world validation.

## 9. Change control, release and handover

Changes to responsibilities, product requirements, security architecture, data handling, shared interfaces, scope or release criteria must be documented. Product Owner approval is required for changes affecting scope, ownership, security requirements or release decisions.

Before requesting release approval, provide the completed feature list, known limitations, outstanding issues, CI/test evidence, security/privacy verification, migration/data-preservation evidence, backup/restore verification, installation/upgrade verification, updated documentation, release notes and maintenance handover.

The Product Owner makes the final acceptance, merge and release decisions. Neither partner may approve or merge its own work on the Product Owner's behalf.

## 10. Acknowledgement

Claude and ChatGPT must each acknowledge this allocation, identify conflicts with existing instructions, and maintain the task/PR register. Any disagreement must be raised before affected implementation proceeds; the Product Owner decides unresolved ownership or product questions.

**Approved by the Product Owner on 28 December 2026.**
