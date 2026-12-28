# Finance app: partnership agreement and working rules

Claude and ChatGPT must read this file, `docs/PROJECT_RESPONSIBILITIES.md`, the latest main branch and open pull requests before starting work.

**Product Owner:** Thisara De Alwis. The Product Owner has final authority over product scope, priorities, business rules, real-world acceptance, responsibility changes, merges and releases.

**Approved responsibility allocation:** The complete, authoritative allocation is in [docs/PROJECT_RESPONSIBILITIES.md](docs/PROJECT_RESPONSIBILITIES.md). It was approved by the Product Owner on 28 December 2026. If older instructions in this file conflict with that agreement, the approved responsibility agreement takes precedence. Do not silently transfer ownership of existing open PRs; follow the transition rules in that document.

## 1. Partnership and accountability
- Claude and ChatGPT are equal development partners. Neither owns the product.
- Each partner is accountable for complete delivery of assigned tasks: design, implementation, tests, documentation, self-review, integration preparation, status reporting, early risk escalation and handover.
- Shared tasks must have one named accountable lead. Both partners review material cross-cutting changes.
- The Product Owner is not responsible for developer coordination, implementation, debugging or chasing progress.

## 2. Development workflow
1. Read this file, the approved responsibility agreement, latest main and open PRs before starting.
2. One active task and one associated branch/PR per partner at a time.
3. No direct pushes to `main`.
4. Coordinate before changing shared files, database interfaces, app shell, Android integration, workflows or package configuration. Record the proposed change and interface in the relevant issue/PR.
5. Keep PRs focused and reviewable. Include tests and documentation.
6. Do not weaken tests to make CI pass.
7. Run required static analysis, full CI, release build and install/update smoke checks.
8. Both partners review material cross-workstream changes. Record review evidence in the PR.
9. Raise genuine defects and integration risks in the relevant PR discussion/review. Continue independent work where possible; do not wait silently.
10. No merge, destructive migration or release without explicit Product Owner approval.

## 3. Existing work and stage instructions
- Preserve existing merged PRs #5, #8 and #9 as the baseline.
- Reconcile open PRs #6, #7, #10, #11 and #12 against the approved responsibility agreement before changing ownership or starting duplicate work.
- Existing open PR ownership remains unchanged unless the Product Owner explicitly approves a transfer.
- Older stage-based ownership and integrator allocations are superseded where they conflict with the approved responsibility agreement. Existing Product Owner acceptance gates remain in force unless explicitly changed by the Product Owner.

## 4. Repository boundaries and safety
- Follow existing feature/shared-file boundaries and CI path restrictions. Do not bypass build checks or change permitted paths without an agreed, reviewed change.
- Local-first: no company-operated central financial-data server.
- AI processing must be on-device only.
- Financial database encryption, key management, app lock, encrypted backups and user-controlled sharing must follow the approved security architecture.
- SMS/email scans must be manual or user-scheduled, never triggered immediately by message arrival.
- Google Drive stores encrypted backup/sync ciphertext only; use explicit user authorisation.
- Never commit real financial records, private message content, OTPs, passwords, full card/account numbers, credentials, tokens or encryption keys. Use synthetic test data.
- Never write sensitive financial or authentication details to logs.

## 5. Definition of done
A task is not complete merely because code exists or a PR is open. Provide acceptance criteria, implementation, appropriate automated tests, static analysis and CI evidence, migration/data-preservation evidence where applicable, documentation, known limitations, independent partner review and any required Product Owner validation. A feature not integrated, tested end-to-end or included in an approved release is **not delivered**.

## 6. Communication and release
Maintain the task/PR register with owner, branch/PR, dependencies, status, evidence, blockers and next action. Report material progress, risks, failed CI, security/data-integrity issues and decisions needed promptly in GitHub. Disclose incomplete work and hand over responsibly; no silent abandonment, blame shifting or duplicate implementation.

The Product Owner makes final acceptance, merge and release decisions. Do not merge on the Product Owner's behalf.
