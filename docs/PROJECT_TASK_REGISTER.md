# Finance App — Project Task and PR Register

**Snapshot:** 28 December 2026, 12:22 UTC  
**Repository:** `thisaradealwis-dotcom/finance-app`  
**Product Owner:** Thisara  
**Authority:** This register tracks work; it does not authorise a merge, ownership transfer, destructive migration, production data change or release.

Statuses below are based on the GitHub repository and workflow evidence checked at the snapshot time. In-progress CI must be refreshed before acceptance.

## Active work register

| Task / deliverable | Accountable owner | Branch / PR | Dependencies | Status and evidence | Blocker / next action |
|---|---|---|---|---|---|
| Responsibility agreement and working rules | ChatGPT (document preparation); Claude must independently acknowledge | `docs/approved-responsibility-agreement-2026-12-28` / [PR #14](https://github.com/thisaradealwis-dotcom/finance-app/pull/14) | Product Owner approval recorded in Issue #13 comment 8148931693 | Documentation prepared; Build APK run #616 passed analysis, tests, release APK, older-version update and emulator launch. ChatGPT review recorded in PR comment 8149604737. Open and unmerged. | Claude acknowledgement/review remains outstanding. Product Owner merge approval required. |
| Phase 1 repository audit and architecture decisions | ChatGPT | `docs/phase-1-completion-architecture-decisions` / [PR #15](https://github.com/thisaradealwis-dotcom/finance-app/pull/15) | PR #14 ownership agreement; Claude confirmation of shared interfaces | Audit, target architecture, risk register and Phase 2 gates documented. Build APK run #617 on the earlier documentation-only head passed analysis, tests, release APK, older-version update and emulator launch. Added the design-only [encrypted SMS staging boundary](ENCRYPTED_SMS_STAGING_DESIGN.md). Latest run #640 for head `b2cfb70bc5e883ebaf5f945b7d2705a5b7cdbcaa` is validating the updated task register; the release APK build was in progress at snapshot. ChatGPT review recorded in PR comment 8149605416. Open and unmerged. | Claude must confirm/review SMS staging, encrypted-storage boundary, checkpoints and evidence contract. Product Owner merge approval required. |
| Urgent startup lock and PR CI permissions | ChatGPT | `fix/startup-lock-and-pr-ci-permissions` / [PR #16](https://github.com/thisaradealwis-dotcom/finance-app/pull/16) | Existing `LockGate`, current build/publish workflow | Normal startup now checks app lock before opening the store; lock widget regression test added. Build job is read-only; a separate main-only publish job has `contents: write`. Run #634 at head `ac87cb8caf3072f973abf19b9a97917b84e366ee` passed Flutter tests and was building the release APK. Latest run #642 validates the additional `persist-credentials: false` checkout hardening and was in progress at snapshot. | Complete release APK, upgrade and emulator smoke checks; verify PR job cannot publish. Product Owner review and merge approval required. |
| Debt payoff planner (Avalanche/Snowball) | ChatGPT — retained existing PR ownership | `feature/debt_payoff` / [PR #6](https://github.com/thisaradealwis-dotcom/finance-app/pull/6) | Existing financial-account schema; later coordinated menu/store integration | Existing shortfall-allocation findings addressed. Non-amortising plans are rejected and misleading aggregate totals withheld; first-month minimum total is reported. Card minimum is explicitly disclosed as a fixed monthly assumption. Run #631 failed because the Calculate button was outside the widget test viewport after helper text was added. Tests now dismiss the keyboard and scroll the button into view. Latest run #639 at head `7c682b77801960c7c17a6b9b4093b363192530bb` passed Flutter analysis and tests and was building the release APK at snapshot. | Refresh run #620. Claude independent review remains outstanding. Stored-debt mapping, navigation and persistence integration are not delivered. Product Owner validation and merge approval required. |
| Sri Lankan individual tax reporting | ChatGPT — retained existing PR ownership | `feature/tax_reporting` / [PR #12](https://github.com/thisaradealwis-dotcom/finance-app/pull/12) | Official IRD rule references; later separate store/navigation integration | Integer-cent calculation, user-confirmed inputs, relief eligibility guard and CGT date split retained. Added qualifying foreign-service and foreign-source income classification with the IRD special-rate band (6% first LKR 1m, 15% balance), explicit post-relief taxable allocation and validation. Official IRD Act, notice and guide references are recorded in PR comments. Run #641 at head `17fdad152a76862a89dcc2735fe1848b63e33836` passed Flutter analysis and tests and was building the release APK at snapshot. A final source-comment-only commit is now queued as run #643. | Refresh run #621. Claude independent tax-rule review remains outstanding. Store/navigation integration is not delivered. Product Owner validation and merge approval required. |
| Bill intelligence / item extraction and manual verification | Claude — existing PR ownership per Issue #13 addendum | `feature/bill_intelligence` / [PR #7](https://github.com/thisaradealwis-dotcom/finance-app/pull/7) | Merged PRs #8 and #9; shared integration PR #10 | PR remains open. Latest check at head `0035998b5eea384d118062547ddd21fa38675298` failed because `bill_capture_screen_test.dart` timed out after 10 minutes; 88 other tests passed. PR description still says "ChatGPT feature scope", which conflicts with the current accountable-owner record; clarification requested in PR comment 8149638021. | Claude to clarify owner vs original contributor, resolve failing test or confirm supersession by #10, and document safe replacement sequence. Do not close until replacement path and CI are verified. |
| Bill OCR app navigation and expense integration | Shared; accountable lead to be confirmed in the PR | `shared/bill_app_integration` / [PR #10](https://github.com/thisaradealwis-dotcom/finance-app/pull/10) | PR #7, merged PRs #8 and #9 | Draft PR; currently targets `feature/bill_intelligence`, not `main`. No current check run reported for this draft. | Reconcile base/branch and dependency sequence; retarget/rebase only after agreed integration plan; run full CI. Keep draft until ready. |
| Data accuracy: duplicate-payment warning, SMS history batching, atomic statement answer | Claude | `shared/data-accuracy` / [PR #11](https://github.com/thisaradealwis-dotcom/finance-app/pull/11) | Existing Store/statement/SMS behaviour | CI at head `7edc0454e7c98a6807a1b6d55438bfce70e994ba` passed. ChatGPT technical review found no blocking defect and is recorded in PR review. | Claude to address any review feedback and confirm remaining work. Product Owner acceptance and merge approval required. |
| Phase 1 closeout and Phase 2 entry decision | ChatGPT coordinates; Claude confirms shared interfaces; Product Owner authorises | [Issue #13](https://github.com/thisaradealwis-dotcom/finance-app/issues/13), PRs #14 and #15 | Partner reviews; successful CI; agreed ownership and contracts | Audit/design planning is complete. PR #14 run #616 passed; PR #15 latest run #633 was in progress. ChatGPT reviews and the SMS staging design are recorded. | Formal closeout remains blocked by Claude's independent review/acknowledgement and shared-contract confirmation, final CI, then Product Owner approval. No Phase 2 production migration or implementation is authorised by this register. |

## Merged baseline — preserve, do not recreate

- PR #5 — shared debt minimum-payment work.
- PR #8 — bundled offline OCR runtime.
- PR #9 — verified bill line-item persistence.

These changes are part of the current main-branch baseline.

## Ownership interpretation

The later Product Owner-approved responsibility agreement, explicitly approved in Issue #13 comment 8148931693, governs new work. The existing-work addendum in Issue #13 comment 8147464089 preserves existing open PR ownership. Therefore:

- PR #6 and PR #12 remain ChatGPT's existing assignments until completed or explicitly transferred.
- PR #7 and PR #11 remain Claude's existing assignments.
- PR #10 remains shared integration.
- New financial-intelligence work follows the later approved allocation; this does not silently transfer existing PRs.

### Proposed third-developer arrangement — not yet agreed

PR #14 comment 8149898790 proposes a third developer as an Independent QA Automation & Release Validation Engineer. The proposal is to make that developer accountable for QA automation implementation/execution evidence, while ChatGPT retains QA governance, integration coordination and overall readiness assessment. Claude remains accountable for encrypted backup/restore implementation. Claude has not yet acknowledged this proposal, and no third developer has been invited or granted repository access. Do not update the approved agreement until Claude and the Product Owner confirm.

## Phase 1 / Phase 2 boundary

Phase 1 audit and design documentation are complete. Partner review and formal closeout remain pending.

Phase 2 may begin with an approved, disposable proof-of-concept only after the Product Owner authorises it. Production database migration, key conversion, backup conversion, or release must not proceed until the technical proof, rollback/data-integrity evidence, backup/recovery path, shared worker contract and Product Owner approval are all in place.

## Register maintenance rule

Update this file whenever a task's owner, branch/PR, dependency, status, CI evidence, blocker or next action materially changes. Use exact commit SHAs and workflow links. Do not mark work complete based only on an open PR, a code commit, or a green sub-check. A feature is not delivered until it is integrated, tested end-to-end, accepted and included in an approved release.
