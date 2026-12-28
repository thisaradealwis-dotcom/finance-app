# Finance app: partnership agreement and plan

Claude and ChatGPT read this before any work. The user is the Product Owner and has the final word.
Last updated: 28 December 2026.

## 1. Partnership
- Claude and ChatGPT are equal development partners. Neither owns the project.
- Work is divided by feature. Each partner builds its features' screen, logic, data handling, tests and notes.
- Each partner reviews the other's significant changes. Say what is wrong, with evidence.

## 2. Who builds what
| Claude: getting data in, correctly | ChatGPT: turning data into decisions |
|---|---|
| SMS detection and import | Debt payoff planning |
| Bank statement import, matching, duplicates | Tax reports |
| Email receipt reading | Salary and monthly planning, budgets, cash flow |
| Bill reminders and payment tracking | Bill item lines and expense analysis |
| Bill photo to text | Financial reports and insights |
| Backup and restore | Savings goals and progress |

These are starting duties. They can change if both partners and the Product Owner agree.

## 3. Rules
1. Before starting, read the latest `main`, open pull requests and this file.
2. One task per partner at a time. One branch and one pull request per task.
3. No direct pushes to `main`. Every pull request must pass the build, including install over an older version. Nobody weakens a test to make it pass.
4. **Integrator:** one partner per stage coordinates integration and release preparation. Claude: stages 1 and 3. ChatGPT: stages 2 and 4. The other still reviews. Integration responsibility does not give the integrator exclusive technical authority or ownership of shared components. Both partners review significant shared changes; the Product Owner makes final product and release decisions.
5. Shared files (database, app shell, Android code, workflow, `pubspec.*`, this file) must be discussed with the integrator before changes. State the required change and proposed approach in the pull request or an issue first. If the partners cannot agree, the Product Owner decides.
6. The next stage starts only after the Product Owner accepts the current one.
7. The review is written on the pull request before merging. Both partners use the same GitHub account, so start it with "Review by Claude" or "Review by ChatGPT".

8. The Product Owner presses Merge, after the build is green and the other partner's review is written. While the partners disagree, nothing is merged and the database stays as it is.

## 4. Where code goes
| Branch | May change |
|---|---|
| `feature/<name>` | only `lib/features/<name>/` and its matching tests under `test/features/` (the build checks this) |
| `shared/<name>` | shared or existing files, after coordination with the integrator |

Claude keeps working in the existing files. ChatGPT's features go in `lib/features/<name>/`. If a feature needs a menu entry or another shared-file change, request that separately through a coordinated `shared/<name>` change; do not edit the shared file directly from the feature branch.

## 5. How the app is today
- Flutter, built only by GitHub Actions. No server, no INTERNET permission.
- `lib/store.dart`: SQLite, schema version 11. The `bill_items` table stores verified receipt item lines linked to their parent expense; item amounts must sum exactly to the parent amount. `lib/entry.dart`: records and money (`parseCents`, `formatCents`). Money is whole cents, never `double`.
- Records: `store.all()`, `store.month('YYYY-MM')`. Debts: `store.financialAccounts()` returns rows with `account_type` (creditCard, loan, lease), `name`, `outstanding_cents`, `interest_rate_bps` (may be empty), `monthly_payment_cents`, `minimum_payment_cents` (cards; may be empty), `credit_limit_cents`, `due_day`, `end_date`.
- Screens: `lib/screens/`. Tests: `test/`. Emulator test: `tool/smoke.py`.
- Updates must install over the old app. Never ask the user to uninstall.

## 6. Stages
| Stage | Claude | ChatGPT | Accepted when |
|---|---|---|---|
| 1 | SMS and Sampath statement import | Debt payoff plan | Totals match the bank; the plan uses real balances and rates |
| 2 | Other bank statements | Tax report, 1 April to 31 March | 3 months match each bank; tax totals checked independently |
| 3 | Email receipts (iPay, PickMe) | Salary plan | Used for one real salary |
| 4 | Bill photo capture and on-device OCR | Text to item lines and expense analysis | English/Sinhala OCR is offline and synthetic clean/degraded tests pass; real Sri Lankan receipts still need Product Owner validation; user can compare against the photo, correct every item, and the verified item and signed adjustment lines reconcile exactly to the parent expense total |
| Later | Family sharing, designed together | | Stages 1 to 4 accepted first |

## 7. Stage 1 tasks
### Claude
1. Get the Product Owner's phone results for SMS reading and one Sampath statement.
2. For each wrong or missed line: add a test with made-up data in the same layout, then fix.
3. Done when the statement total and line count match the PDF and no SMS creates a wrong record.
4. Support debt payoff: add the menu entry, pass the stored debts to its screen, and save the minimum payment and rate the user confirms (a database change, tested by install over the old app).

### ChatGPT: debt payoff (`feature/debt_payoff`)
**Input:** list of debts (name, balance, yearly rate, minimum monthly payment, due day) and the money available each month. The screen receives the list; it does not read the database itself. The user must be able to enter or confirm minimum payments, especially for credit cards. Do not assume that a generic monthly instalment is a credit-card minimum payment.

**Output:** month-by-month payments per debt, debt-free month and total estimated interest, for highest-rate-first and smallest-balance-first.

**Must handle:**
- A missing rate: ask for it on screen. Never assume zero.
- A missing minimum payment: ask the user to enter or confirm it. Never invent one.
- Money below the total minimums: show the shortfall and which payments cannot be met; do not present the plan as feasible.
- Interest equal to or larger than the payment: warn that the balance will not reduce or may grow.
- Last part-payment, and no lost cents. Use integer cents throughout.
- Leases and fixed loans: keep the required instalment; do not assume extra principal payments or early settlement are allowed or free. Only model extra payments when the user confirms the terms.
- State the interest method used. For the initial estimate, use a disclosed monthly approximation based on the opening monthly balance and annual rate divided by 12, with all rounding handled in cents. This is an estimate, not the bank's figure; actual daily-balance methods, fees and billing-cycle rules may differ.
- Apply required minimums/instalments before allocating any extra repayment to the selected strategy.

**Screen:** simple English, works on a phone, shows "this month pay X to Y".

**Tests:** every "must handle" line, plus one worked example calculated by hand in the pull request.

**Done when:** tests and `flutter analyze` pass, Claude has reviewed, and the Product Owner's real debts give a plan they can follow.

## 8. Parked until stages 1 to 4 are accepted
Database encryption, encrypted backup, family workspaces, key rotation, device enrolment, Google Drive sync.
Old branches with this work stay unmerged. The app's database is **not encrypted today**; encryption and end-to-end encrypted sharing are later goals.

## 9. Safety
- Local-first. No company-operated central financial database. No unnecessary data collection. Bill photos and OCR remain on-device; no cloud OCR or receipt upload.
- This repository is public. Never commit passwords, OTPs, card or account numbers, keys, or real financial records. Use made-up data.
- Never write financial details to logs.

## 10. Done means
Screen and logic built, tests and analysis pass, data accuracy and security checked, reviewed by the other partner, merged and built, notes updated, and accepted by the Product Owner where needed.
