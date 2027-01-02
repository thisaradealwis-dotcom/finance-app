# Finance App — Development Task Register

**Snapshot:** 2 January 2027  
**Product Owner:** Thisara De Alwis  
**Sole Developer:** ChatGPT  
**Independent Project Manager / Reviewer:** Claude

This register tracks tasks and evidence. It does not authorise merges, releases, destructive operations or repository changes.

## Delivery rules
- One active unfinished development task globally.
- One Task ID per focused PR, created from latest approved `main`.
- Complete implementation, applicable developer tests, build verification, documentation and evidence before opening a PR.
- After PR creation, the next independent task may start while Claude reviews. Dependent work waits for prerequisite merge.
- Track development, testing, build, PR, Claude review, corrections, Product Owner acceptance, merge authorisation, merge and post-merge verification separately.
- Test results count only when supported by actual CI/workflow output or recorded test output.
- Product Owner decisions count only when given directly by the Product Owner or written in approved project instructions.
- No merge or release without explicit Product Owner authorisation.

## PR reconciliation snapshot
| PR | State | Current assessment |
|---|---|---|
| #63 | Open | Previously identified mixed-scope changes and failed emulator smoke test. Preserve pending fresh diff/CI review; do not merge as-is. |
| #68 | Merged | Cleanup merged at `a0a6304`. Its deletions are reviewed in the PR discussion; see the follow-up audit record before treating all removals as safe. |
| #69 | Open | Dependabot update targets the Phase 2 POC workflow deleted by #68; likely obsolete/superseded. Do not close without Product Owner authorisation. |
| #70 | Open | Dependabot download-artifact update affects the build workflow. A green PR run does not prove the publish-only job; verify the relevant workflow path. |
| #71 | Open | GOV-001 governance correction. Updated from latest main and corrected for Claude's review findings. Not merged. |

## Current tasks
| Task ID | Objective | Branch / PR | Development | Developer tests / build | Claude review | PO acceptance | Merge authorisation |
|---|---|---|---|---|---|---|---|
| GOV-001 | Establish sole-developer, independent-review and one-task governance | governance/sole-developer-parallel-review / PR #71 | Complete | Documentation-only; verify CI status | Changes requested; corrections in progress | Pending | Not authorised |
| T01 | Prevent credit-card payments being counted as spending; see Issue #72 | `task/T01-credit-card-payment-transfer` / PR #73 | Developer complete | CI run #1859 passed: analyze, Flutter tests, release APK, no INTERNET permission and emulator smoke test | Awaiting independent review | Pending | Not authorised |\n| T02 | Secure SMS staging and encrypted data handling | `task/T02-secure-sms-staging` / PR pending | In progress | In progress; native crypto tests added to CI | Not yet requested | Pending | Not authorised |

## Scope and architecture reminders
- App core remains local-only: no backend, hosted APIs, cloud database/storage API, sync, internet communication or external AI; no Android INTERNET permission.
- Approved exceptions only: (1) user's own optional Apps Script export to their own Drive for manual app import; app does not connect to Gmail/Google; direct Gmail integration is excluded; (2) optional user-started encrypted backup to Drive via Android system file picker, not Drive API.
- Apps Script export intermediates may be readable and are not encrypted backups.
- Credit-card purchases are spending; paying the credit-card balance is a transfer, not spending.
- Transfers between the user's own accounts are neither income nor spending.
- Preserve idempotent imports and the canonical single-ledger direction.
