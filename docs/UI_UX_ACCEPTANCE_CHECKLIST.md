# UI/UX acceptance checklist

This checklist is for the personal finance app before Product Owner user-acceptance testing. Use synthetic records first. Do not enter real financial data until the approved encryption, migration and backup/restore work is validated.

## Navigation and global behaviour
- [ ] Home, Activity, Messages, Reports and More remain on the selected tab when switching away and back.
- [ ] Unvisited tabs do not perform unnecessary data loads before first opening.
- [ ] Back navigation returns to the previous screen without losing an unfinished form.
- [ ] All icon-only controls have meaningful tooltips or semantic labels.
- [ ] Layout remains usable at narrow Android widths and with system font scaling enabled.
- [ ] Keyboard does not cover the active field or primary action.
- [ ] Loading, empty, no-results, success and failure states are distinguishable.

## Home and transactions
- [ ] Month navigation and recorded income/expense totals are understandable.
- [ ] First-use empty state explains how to add a record.
- [ ] Add/edit/delete flows provide clear confirmation or feedback.
- [ ] Search and filters can be cleared; no-results is distinct from no data.
- [ ] Refresh does not duplicate or alter transactions.
- [ ] Backup actions clearly identify unencrypted legacy exports until encrypted backup is available.

## Messages and statement reconciliation
- [ ] SMS access is user initiated or user scheduled; there is no immediate automatic reading.
- [ ] SMS candidates are reviewable and are not saved without user confirmation.
- [ ] Offers/promotions remain separate from the transaction ledger.
- [ ] Statement import explains that lines are not changed until reviewed and confirmed.
- [ ] Ambiguous matches and transfers are clearly distinguished from confirmed outcomes.
- [ ] Permission, password, file and parser errors are actionable and do not expose exception details or message contents.

## Bills and financial accounts
- [ ] Empty states explain how to add the first bill/account.
- [ ] Amounts, interest rates, due dates and minimum payments have clear labels and validation.
- [ ] Saving, editing, archiving and reminder failures provide safe feedback.
- [ ] Long provider/account names and large LKR values do not overflow.
- [ ] Calendar integration is optional; in-app bill tracking remains usable without it.

## Financial Advisor and intelligence
- [ ] Recorded figures are clearly distinguished from estimates and forecasts.
- [ ] Insufficient history is explained rather than presenting false precision.
- [ ] Recurring payments, subscriptions and transfers are labelled as candidates until confirmed.
- [ ] Debt interest and payoff assumptions are visible near the estimate.
- [ ] Unusual expense amounts are not described as fraud detection.
- [ ] Offline Q&A rejects empty input, shows progress and labels the response.
- [ ] Gemini Nano and LiteRT-LM are clearly optional; built-in analysis remains available without either model.
- [ ] Model selection/download actions show progress and recoverable failure states.
- [ ] No merchant names, notes, account names, transaction rows or user questions are sent to generative model prompts.

## Accessibility and localisation
- [ ] Test Android 11 small-screen layout and at least one larger display.
- [ ] Test 1.3x and 1.5x system font scaling.
- [ ] Verify colour contrast, focus order, touch target size and TalkBack labels.
- [ ] Check Sinhala and Tamil merchant text, mixed-language labels and long text wrapping.
- [ ] Check LKR formatting for small, large and negative values.

## Release gates
- [ ] Exact-head Flutter analysis and all Dart tests pass.
- [ ] API 24 core and API 26+ Gemini APKs build.
- [ ] Android 11 and Android 14 emulator smoke tests pass.
- [ ] Physical-device visual review is completed.
- [ ] SQLCipher, legacy database migration and encrypted backup/restore are independently verified before production financial data is used.
- [ ] No PR merge, release or deployment occurs without Product Owner approval.


## Current integration note — 30 Dec 2026

This checklist is now intended to run against the encrypted SQLCipher build (PR #31), the on-device Advisor and Financial Intelligence stack. Background SMS scanning remains disabled; use the foreground manual review flow. Physical-device validation is still required before production use.
