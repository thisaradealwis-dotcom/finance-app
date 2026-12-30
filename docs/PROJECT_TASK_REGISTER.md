# Finance App — Current Remaining Work and Ownership Register

**Snapshot:** 30 December 2026 — Product Owner ownership update  
**Repository:** `thisaradealwis-dotcom/finance-app`  
**Product Owner:** Thisara De Alwis  
**Development partners:** Claude and ChatGPT only  
**Purpose:** Current source of truth for remaining work, accountable ownership, dependencies, evidence and next actions.

This register is a planning and accountability document. It does not authorise a PR merge, production database/schema migration, destructive data operation, release, publishing, deployment, signing-key change or repository-settings change. Those remain subject to explicit Product Owner approval.

## 1. Ownership rules applied

The approved two-developer model remains: Claude and ChatGPT only. The Product Owner has now explicitly assigned **all remaining development work across the project to ChatGPT**, with one exception: Claude owns **validation, maintenance and fixes for the existing Google Apps Script → Google Drive email importer delivered in merged PR #48**. ChatGPT owns every other email task, including Android Share-to-App, email security, sender rules, duplicate detection and integration. ChatGPT also owns Family Workspaces/multi-device sharing and all other remaining implementation, integration, QA and release preparation. This supersedes earlier task allocations in this register. The Product Owner and Claude retain final PR merge decisions; the Product Owner retains all existing approval gates. No third developer is added.

| Owner | Accountable areas |
|---|---|
| **ChatGPT** | All remaining development and integration: encrypted storage/recovery; bill/receipt OCR; SMS and statement ingestion; on-device Advisor and financial intelligence; Family Workspaces/multi-device sharing; Android Share-to-App email and all email work except the specific #48 importer task; app security; backup/restore; QA/CI; documentation; release preparation; project coordination. |
| **Claude** | One bounded email task only: validate, maintain and fix the already-merged Google Apps Script → Google Drive email importer from PR #48, including tests and documented handover. No other implementation work is assigned to Claude under this updated allocation. |
| **Joint, one accountable lead named below** | Shared interfaces, cross-workstream integration, security review, regression testing and handover. A joint task must still have one accountable lead. |
| **Product Owner** | Product decisions, real-world acceptance, approval of ownership/scope/security changes, production migrations, PR merges and releases. Not assigned developer implementation work. |

Existing PR ownership is not silently changed. Where a current PR is a replacement or consolidation, the owner listed below applies to the remaining deliverable, not to an unapproved merge or transfer of the old PR.

## 2. Active remaining-work register

Priority: **P0** = blocks safe integration or real financial-data use; **P1** = required for the committed product scope; **P2** = follow-on completion and polish.

| ID | Remaining deliverable | Priority | Accountable owner | Current PR / evidence | Dependencies | Status and next action |
|---|---|---:|---|---|---|---|
| R01 | Production SQLCipher Store, Android Keystore-wrapped database key, fail-closed access, plaintext DB migration with preservation and rollback | P0 | **ChatGPT** | [PR #31](https://github.com/thisaradealwis-dotcom/finance-app/pull/31) | Current `main`; agreed worker/storage interface | Open draft. Exact-head run #1360 passed dependency resolution, Flutter analysis/tests, release APK compilation, merged-manifest/permission audit and SMS containment audit, then failed because the debug-only Phase2PocActivity incorrectly had the MAIN/LAUNCHER intent filter; Flutter integration_test launched that native POC instead of MainActivity and timed out waiting for the Dart VM service. ChatGPT removed the POC launcher filter in commit `04a6021d8f07af1b517a4026f79b89732185452f`. The branch is now 13 commits behind current main and diverged; current-main changes overlap the workflow, MainActivity, statement screen and smoke test. Reconcile those four files carefully before exact-head CI; do not overwrite merged #48/#54 behaviour. Then prove migration/rollback and no plaintext DB path. No real-user DB migration. |
| R02 | Recovery passphrase, versioned KDF/key envelope, key rotation/recovery behaviour and authenticated restore-key contract | P0 | **ChatGPT** | Security/key work is partly represented in [PR #31](https://github.com/thisaradealwis-dotcom/finance-app/pull/31); earlier [PR #24](https://github.com/thisaradealwis-dotcom/finance-app/pull/24) is closed unmerged/superseded | R01; Android Keystore; agreed backup format | Not release-ready. Complete and test first-device setup, recovery phrase, wrong-phrase/tamper handling, recovery rotation on an authenticated old device, and unrecoverability if both device and phrase are lost. Never store plaintext keys/passphrases. |
| R03 | Encrypted backup package, user-visible Google Drive/document-provider file workflow, attachment/settings coverage, integrity verification, restore preview and non-destructive new-device restore | P0 | **ChatGPT** | Backup foundation is present in [PR #31](https://github.com/thisaradealwis-dotcom/finance-app/pull/31); [PR #24](https://github.com/thisaradealwis-dotcom/finance-app/pull/24) is closed unmerged | R01, R02; agreed backup manifest and key envelope | End-to-end restore is not yet verified. Confirm exactly what is backed up (including bill photos and essential settings), what is excluded, compatibility, tamper rejection, conflict preview, interrupted restore rollback and Google Drive stores ciphertext only. |
| R04 | SMS ingestion safety, durable per-source checkpoints, idempotency, manual/user-scheduled scanning and safe retry/resume | P0 | **ChatGPT** | SMS worker containment is in [PR #31](https://github.com/thisaradealwis-dotcom/finance-app/pull/31); design: `docs/ENCRYPTED_SMS_STAGING_DESIGN.md` | R01 and an agreed encrypted staging interface | Background SMS worker is deliberately disabled/no-op; foreground user-initiated reading remains. Do not re-enable background scanning until encrypted staging is implemented and tested. Implement durable checkpoints, historical/incremental separation, retries and no arrival-triggered scans. |
| R05 | Bill/receipt capture, offline OCR, editable line-item review, arithmetic validation, explicit save and encrypted attachment lifecycle | P1 | **ChatGPT** | Canonical candidate: [PR #51](https://github.com/thisaradealwis-dotcom/finance-app/pull/51). [PR #49](https://github.com/thisaradealwis-dotcom/finance-app/pull/49) and [PR #50](https://github.com/thisaradealwis-dotcom/finance-app/pull/50) are earlier/superseded stages. [PR #7](https://github.com/thisaradealwis-dotcom/finance-app/pull/7) is closed unmerged. | R01; merged OCR/runtime and bill-line persistence baseline (#8/#9) | Rebase #51 onto current encryption head. Verify Android 11 physical device, English/Sinhala OCR, low-quality receipts, manual correction, totals/discounts, duplicates against imported transactions, cancellation and temporary-file cleanup. Exact-head CI/device validation remains outstanding. |
| R06 | Bill OCR navigation/expense-ledger integration and reconciliation of any unique work in older integration PR | P1 | **ChatGPT** integration lead; Claude owns OCR feature behaviour | [PR #10](https://github.com/thisaradealwis-dotcom/finance-app/pull/10) remains open; its base is the encryption branch and it overlaps the newer #51 path | R05 and R01 | Audit changed files against #51. Keep only unique integration work; avoid duplicate capture/review flows. Agree the canonical branch and rebase before testing. Do not merge both implementations. |
| R07 | On-device Advisor runtime/model bridge and offline-only transaction/financial Q&A foundation | P1 | **ChatGPT** | [PR #36](https://github.com/thisaradealwis-dotcom/finance-app/pull/36) | R01; on-device-only architecture | Open draft; exact-head workflow was cancelled. Rebase onto current #31 head, verify core build has no cloud/network AI dependency, and run unit, integration and device tests. |
| R08 | Financial Intelligence V2: recurring income/payments, cash-flow forecasts, budgets, debt/bill insights, confidence/provenance and explainable recommendations | P1 | **ChatGPT** | [PR #40](https://github.com/thisaradealwis-dotcom/finance-app/pull/40) | R07 then R01 | Open draft; exact-head workflow was cancelled. Rebase after #36, verify calculations with synthetic scenarios, distinguish confirmed data from inference, and test ambiguous/insufficient-history cases. |
| R09 | Advisor UI, navigation, dashboard and usability/accessibility integration | P1 | **ChatGPT** | Canonical candidate [PR #47](https://github.com/thisaradealwis-dotcom/finance-app/pull/47); older [PR #42](https://github.com/thisaradealwis-dotcom/finance-app/pull/42) is superseded | R08 → R07 → R01 | Rebase sequentially after parent PRs. #47 exact-head workflow was cancelled; #42 is not the canonical path. Complete Android 11/14, font scaling, TalkBack, Sinhala/Tamil and narrow-screen acceptance. Retire #42 only after unique changes are checked. |
| R10 | Email Integration: preserve and validate existing Apps Script/Drive importer; Android Share-to-App, local extraction, sender rules, sensitive-content rejection, duplicate detection and explicit user approval | P1 | **ChatGPT** (all email work except the #48 importer maintenance task) | Consolidation candidate [PR #53](https://github.com/thisaradealwis-dotcom/finance-app/pull/53); older [PR #45](https://github.com/thisaradealwis-dotcom/finance-app/pull/45) is superseded. Existing merged baseline: [PR #48](https://github.com/thisaradealwis-dotcom/finance-app/pull/48) and [PR #34](https://github.com/thisaradealwis-dotcom/finance-app/pull/34). | R01/R02 for encrypted local settings; preserve merged #48 and #34 behaviour | #53 exact-head CI run 52718966594 failed at emulator Flutter VM-service startup; analysis, tests, APK compilation and manifest audit passed in inspected logs. Rebase onto current main plus current encryption foundation. Reuse #48 Apps Script importer and #34 pasted-receipt parser; retain only genuinely new Share-to-App and security work. Do not reimplement or merge duplicate importers. Drive exports remain ordinary user Drive files, not app-level E2E ciphertext; keep synthetic data until approved. |
| R11 | Family Workspaces / multi-device sharing: authenticated device identity, workspace keys, verified invitations, roles/account visibility, scoped persistence, encrypted Drive delta sync, conflicts, revocation, key rotation and audit | P1 | **ChatGPT** | Merged prototypes: [PR #20](https://github.com/thisaradealwis-dotcom/finance-app/pull/20) access policy and [PR #22](https://github.com/thisaradealwis-dotcom/finance-app/pull/22) schema POC. Design: `docs/WORKSPACE_ACCESS_DOMAIN.md`, `docs/WORKSPACE_REPOSITORY_BOUNDARY.md`, `docs/WORKSPACE_REPOSITORY_POC.md` | R01/R02/R03; trusted device identity; Product Owner-approved schema/migration plan | Prototype only, not production sharing. Complete trusted session resolver, workspace-scoped repository for every read/write/import/attachment/reminder/AI/export path, data-isolation tests, key envelopes, invitations, encrypted sync, conflict resolution, revocation and rotation. Keep sharing disabled until every gate passes. |
| R12 | App-lock lifecycle, screenshot/recent-app privacy, safe error handling and sensitive-data/log exclusion | P0 | **ChatGPT** | Startup/CI hardening [PR #16](https://github.com/thisaradealwis-dotcom/finance-app/pull/16) is merged | R01/R02; Android lifecycle | Normal startup lock path was corrected in main. Remaining audit work includes Android `FLAG_SECURE` when lock is enabled, recent-task privacy across supported APIs, regression after device credential removal, resume/re-lock behaviour and tests proving sensitive markers do not appear in logs, crash details or UI errors. |
| R13 | Release/CI quality gates: exact APK permission audit artifact, merged manifest allowlist, emulator/install/upgrade checks, synthetic stress/low-storage/interrupted-write tests and regression matrix | P0 | **ChatGPT** QA lead; Claude tests own features | CI and security findings in [Issue #17](https://github.com/thisaradealwis-dotcom/finance-app/issues/17) | R01–R12 as applicable | Add permission/manifest evidence to every candidate build, not only signed production builds. Diagnose emulator VM-service timeout. Test realistic/upper-bound synthetic data, Sinhala/mixed-language flows, low storage, interrupted writes and recovery. Obtain physical-device evidence before acceptance. |
| R14 | Technical/user documentation, setup, privacy disclosures, backup/recovery guide, feature limitations and handover notes | P2 | **ChatGPT** | Current docs under `docs/`; several feature PRs contain partial documentation | Feature implementations and agreed interfaces | Keep documentation aligned with actual delivered behaviour; explicitly document disabled SMS background scanning, Drive export limitations, backup omissions and workspace-not-ready status. |
| R15 | Project coordination: dependency order, one canonical PR per deliverable, status/CI evidence, blocker reporting and partner review | P0 | **ChatGPT** | This register; [Issue #13](https://github.com/thisaradealwis-dotcom/finance-app) | All active work | Maintain exact owner, branch, PR, dependencies, CI head and next action. One active implementation task/branch per partner. No duplicate feature branches or silent abandonment. |

## 3. Current open PR reconciliation

At the audit snapshot, the repository had 11 open implementation PRs, excluding this documentation-only register PR #55. They are not 11 independent deliverables.

| PR | Current treatment | Accountable owner for remaining work |
|---|---|---|
| #31 — SQLCipher/encrypted recovery | Foundational integration candidate; fix exact-head CI and complete security gates | ChatGPT (backup workflow coordination with Claude) |
| #36 — on-device Advisor | Keep as first Advisor dependency; rebase and validate | ChatGPT |
| #40 — Financial Intelligence V2 | Keep stacked after #36; rebase and validate | ChatGPT |
| #42 — older Advisor UI | Superseded by #47; inspect unique changes, then close when safe | ChatGPT |
| #45 — older Share-to-App email | Superseded/consolidated by #53; inspect unique changes, then close when safe | ChatGPT |
| #47 — Advisor UI/UX | Canonical UI candidate after #40 | ChatGPT |
| #49 — bill intelligence rebase | Superseded stage; compare unique changes against #50/#51 | ChatGPT |
| #50 — bill parser/capture core | Intermediate stage incorporated into #51; compare and avoid duplicate merge | ChatGPT |
| #51 — encrypted bill OCR integration | Canonical bill OCR candidate; rebase and device-test | ChatGPT |
| #10 — older bill app integration | Audit against #51; retain only unique integration work | ChatGPT |
| #53 — email import/share consolidation | Canonical email candidate; reconcile with merged #48/#34 and current #31 | ChatGPT |

Do not close a superseded PR until its unique changes have been compared and either carried forward or explicitly discarded. Do not merge stacked PRs out of dependency order.

## 4. Completed/merged baseline — do not recreate

| PR | Delivered baseline | Remaining caveat |
|---|---|---|
| #6 | Debt payoff planner | Re-run regression and confirm its navigation/persistence integration against current main. |
| #8 | Bundled offline OCR runtime | Reuse; do not create another OCR runtime. |
| #9 | Verified bill line-item persistence | Reuse; validate current bill capture integration. |
| #11 | Data accuracy / duplicate-payment and statement-answer fixes | Continue regression against current SMS/statement work. |
| #12 | Sri Lankan individual tax reporting | Re-run regression and validate rule references when tax year/rules change. |
| #14 | Approved responsibility agreement | This register records later Product Owner overrides. |
| #15 | Phase 1 architecture and risk documentation | Update documentation as implementation evidence changes. |
| #18 | Disposable SQLCipher/Keystore POC | POC is not production migration approval. |
| #20 | Workspace access-control domain prototype | Not authenticated or integrated into production Store. |
| #22 | Workspace schema migration prototype | Not an approved production schema migration. |
| #34 | Pasted PickMe/iPay receipt parsing | Reuse in email/manual receipt flows; avoid duplicate parsing. |
| #48 | Google Apps Script → Drive email export/import | Preserve as the source of truth for that import path. |
| #54 | Direct APK release-link and Email/SMS navigation fixes | Does not itself deliver email ingestion or release approval. |

## 5. Cross-workstream release blockers and Product Owner gates

The app must not be treated as ready for real financial data or public release until all applicable gates are evidenced:

- SQLCipher is the only production financial database path; no plaintext SQLite sidecar, legacy worker or fallback path can access financial data.
- Existing data migration has preservation, interruption and rollback evidence before any production migration is considered.
- Device key and recovery passphrase are separate; authenticated encryption, key-envelope versioning, wrong-key/tamper rejection and recovery behaviour are tested.
- Backup/restore is end-to-end tested on a second device; Drive receives ciphertext only for backup files; coverage and omissions are disclosed.
- SMS/email scanning is manual or user-scheduled, never arrival-triggered; checkpoints and retries are durable and safe.
- No OTPs, passwords, full card/account numbers, raw message bodies or encryption secrets enter logs, backups, AI learning or GitHub/CI artifacts.
- Workspace access is enforced at the trusted repository/database boundary, not only in the UI; sharing remains disabled until identity, isolation, keys, revocation and sync are complete.
- Candidate APK permissions and merged manifest are audited and archived for every build.
- Android physical-device checks cover lock/unlock, app resume, screenshots/recent-apps, OCR, Sinhala/Tamil text, installation/update and low-storage/failure recovery.
- GitHub branch protection and release-environment restrictions must be checked in repository settings by the Product Owner; the connected integration could not verify all settings.
- Product Owner approval is required before production schema/data migration, PR merges, release/publishing/deployment, signing-key changes or repository-settings changes.

## 6. Immediate execution order

1. **ChatGPT:** diagnose and recover #31 exact-head CI; finish the encrypted Store/key boundary and record the worker contract.
2. **ChatGPT:** own bill OCR #51, SMS checkpoint/staging and encrypted ingestion; keep background scanning disabled until safe staging passes.
3. **ChatGPT:** reconcile #53 with merged #48/#34 and current #31; preserve only the unique Share-to-App capability.
4. **ChatGPT:** rebase and validate #36 → #40 → #47 in dependency order.
5. **ChatGPT:** advance Family Workspaces from POC to a reviewed, staged implementation plan; do not enable production sharing before the security gates.
6. **Both:** run cross-workstream regression and device acceptance; document evidence and unresolved limitations.
7. **Product Owner:** review acceptance evidence and make explicit merge/release decisions.

## 7. Definition of done and register maintenance

A task is not complete because code exists, a PR is open, or a sub-check passed. Completion requires agreed acceptance criteria, implementation, tests, static analysis, exact-head CI, integration, relevant device validation, documentation, independent review, known limitations and Product Owner acceptance where required.

Update this register whenever ownership, branch/PR, dependency, status, CI evidence, blocker or next action materially changes. Never report a feature as delivered until it is integrated, tested end-to-end, accepted and included in an approved release.
