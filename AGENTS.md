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
4. **Integrator:** one partner per stage merges and has the final say on database changes and releases. Claude: stages 1 and 3. ChatGPT: stages 2 and 4. The other still reviews. The Product Owner overrules either.
5. Shared files (database, app shell, Android code, workflow, `pubspec.*`, this file) are changed only after the integrator agrees. Say what you need in the pull request or an issue first.
6. The next stage starts only after the Product Owner accepts the current one.
7. The review is written on the pull request before merging. Both partners use the same GitHub account, so start it with "Review by Claude" or "Review by ChatGPT".

## 4. Where code goes
| Branch | May change |
|---|---|
| `feature/<name>` | only `lib/features/<name>/` and `test/features/` (the build checks this) |
| `shared/<name>` | shared or existing files, after the integrator agrees |

Claude keeps working in the existing files. ChatGPT's features go in `lib/features/<name>/`; adding the menu entry is a small `shared/` change.

## 5. How the app is today
- Flutter, built only by GitHub Actions. No server, no INTERNET permission.
- `lib/store.dart`: SQLite, schema version 9. `lib/entry.dart`: records and money (`parseCents`, `formatCents`). Money is whole cents, never `double`.
- Records: `store.all()`, `store.month('YYYY-MM')`. Debts: `store.financialAccounts()` returns rows with `account_type` (creditCard, loan, lease), `name`, `outstanding_cents`, `interest_rate_bps` (may be empty), `monthly_payment_cents`, `credit_limit_cents`, `due_day`, `end_date`.
- Screens: `lib/screens/`. Tests: `test/`. Emulator test: `tool/smoke.py`.
- Updates must install over the old app. Never ask the user to uninstall.

## 6. Stages
| Stage | Claude | ChatGPT | Accepted when |
|---|---|---|---|
| 1 | SMS and Sampath statement import | Debt payoff plan | Totals match the bank; the plan uses real balances and rates |
| 2 | Other bank statements | Tax report, 1 April to 31 March | 3 months match each bank; tax totals checked independently |
| 3 | Email receipts (iPay, PickMe) | Salary plan | Used for one real salary |
| 4 | Bill photo to text | Text to item lines | Items add up to the bill total; can be corrected by hand |
| Later | Family sharing, designed together | | Stages 1 to 4 accepted first |

## 7. Stage 1 tasks
### Claude
1. Get the Product Owner's phone results for SMS reading and one Sampath statement.
2. For each wrong or missed line: add a test with made-up data in the same layout, then fix.
3. Done when the statement total and line count match the PDF and no SMS creates a wrong record.

### ChatGPT: debt payoff (`feature/debt_payoff`)
**Input:** list of debts (name, balance, yearly rate, minimum payment, due day) and the money available each month. The screen receives the list; it does not read the database itself.
**Output:** month-by-month payments per debt, debt-free month and total interest, for highest-rate-first and smallest-first.
**Must handle:**
- A missing rate: ask for it on screen. Never assume zero.
- Money below the total minimums: say which payments cannot be met.
- Interest larger than the payment: say it will never be paid off.
- Last part-payment, and no lost cents.
- Leases and fixed loans: keep the fixed instalment; do not assume early settlement is free.
- State the interest method used. It is an estimate, not the bank's figure.

**Screen:** simple English, works on a phone, shows "this month pay X to Y".
**Tests:** every "must handle" line, plus one worked example calculated by hand in the pull request.
**Done when:** tests and `flutter analyze` pass, Claude has reviewed, and the Product Owner's real debts give a plan they can follow.

## 8. Parked until stages 1 to 4 are accepted
Database encryption, encrypted backup, family workspaces, key rotation, device enrolment, Google Drive sync.
Old branches with this work stay unmerged. The app's database is **not encrypted today**; encryption and end-to-end encrypted sharing are later goals.

## 9. Safety
- Local-first. No company-operated central financial database. No unnecessary data collection.
- This repository is public. Never commit passwords, OTPs, card or account numbers, keys, or real financial records. Use made-up data.
- Never write financial details to logs.

## 10. Done means
Screen and logic built, tests and analysis pass, data accuracy and security checked, reviewed by the other partner, merged and built, notes updated, and accepted by the Product Owner where needed.
