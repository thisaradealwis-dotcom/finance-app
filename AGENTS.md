# Rules for every AI assistant working on this app

Read this first. It is the shared plan. If your work is not listed here, do not build it.

## Who owns what

| Area | Owner |
|---|---|
| `lib/` (except `lib/features/`), `test/` (except `test/features/`), `android/`, `tool/`, `.github/`, `pubspec.*`, database schema, screens, releases, this file | **Main builder (Claude)** |
| `lib/features/<name>/` and `test/features/<name>_test.dart` | **Feature builder (the other assistant)** |

## Feature builder: how to work
1. Start every task from the latest `main`, on a new branch `feature/<name>`.
2. Change only your own two places. The pull request check fails otherwise.
3. Plain Dart only: no screens, database, network, permissions, native code or new packages.
4. You may import `lib/entry.dart` (records, `parseCents`, `formatCents`). Money is whole cents, never `double`.
5. One goal, one pull request to `main`. No direct pushes to `main`.
6. Never use real names, amounts, account or card numbers. Made-up data only. This repository is public.
7. A goal is done when `flutter analyze` and `flutter test` pass and its "done when" line is true.

The main builder reviews, merges and connects it to a screen.

## Feature builder: goals, in order

| # | Folder | What to build | Done when |
|---|---|---|---|
| 1 | `tax_report` | Records and a start year in; totals for 1 April to 31 March out: income by category, tax already deducted, expenses by category, CSV text | Tests cover 31 March / 1 April, deleted records, an empty year, and CSV cells starting `= + - @` |
| 2 | `debt_payoff` | Debts (balance, yearly rate, minimum) and a monthly amount in; month-by-month plan out, highest-rate-first and smallest-first | Tests cover zero rate, amount below the minimums or interest (must say it cannot be paid off), last partial payment, no lost cents |
| 3 | `email_receipts` | Subject, body and date in; merchant, amount, date and reference out, or nothing. Start with iPay and PickMe. **Wait for masked samples from the owner** | Tests cover each sample, a promotion, an OTP and a refund. It never guesses |
| 4 | `bill_lines` | Text already read from a bill photo in; item lines (name, quantity, price) and whether they add up to the total | Tests cover a total that does not match |

## Parked. Do not continue
Database encryption, encrypted backup, family workspaces, key rotation, device enrolment, Google Drive transport.
This work stays on its old branches and is not merged. It may be looked at again after two weeks of real use of the app.

## Main builder: goals
1. Fix whatever the owner finds in the phone test.
2. Releases that install over the old app without losing data.
3. Connect finished features to screens, one at a time.
