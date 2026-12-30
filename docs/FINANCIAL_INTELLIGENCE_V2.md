# Workstream 9 — Financial Intelligence

## Objective

Turn the existing local ledger, statement links, bills and financial-account records into a useful, explainable financial picture. All calculations remain deterministic and on-device. Gemini Nano and LiteRT-LM may explain engine-generated observations only; they never calculate balances, classify a transaction automatically, or execute a payment.

## Data sources and boundaries

- Canonical transactions: active `Entry` records.
- Statement reconciliation: `Link` records. Only `status == transfer` is treated as a confirmed transfer; unconfirmed `ask`, `matched` or `added` lines remain review candidates.
- Commitments: unpaid `Due` records.
- Debt and card balances: active `financial_accounts` rows.
- No schema migration is required for this workstream. No transaction, statement, SMS or account data is changed by analysis.
- Deleted and future-dated entries are excluded. Invalid dates are reported and excluded.
- User-entered merchant names, notes, categories, provider names and account names remain local and are never included in model prompts.

## Intelligence capabilities

1. Recurring payments, subscriptions and standing transfers
   - Detect candidates from repeated merchant/category patterns, amount consistency and weekly, fortnightly, monthly, quarterly or annual cadence. Merchant grouping preserves Sinhala and Tamil text locally.
   - Distinguish likely subscription, recurring bill and recurring payment candidates.
   - Show occurrence count, typical amount, amount range, last payment, next expected date and confidence.
   - Confirmed outgoing statement transfers are also checked for recurring cadence and kept separate from payment candidates. Candidates are not confirmed subscriptions or standing orders; no automatic booking or cancellation.

2. Transfers
   - Summarise user-confirmed statement transfers.
   - Pair opposite-direction lines across different accounts by exact amount and close dates.
   - Show unpaired confirmed transfers and likely transfer-like lines awaiting review.
   - Never reclassify a transaction or remove it from income/expense totals based on a text guess.

3. Debt intelligence
   - Aggregate outstanding balances by account type.
   - Show confirmed interest rates, estimated monthly interest and scheduled loan/lease payments.
   - Estimate payoff duration only when a fixed monthly payment and confirmed rate exist; clearly state the constant-rate/no-new-borrowing assumptions.
   - Credit-card minimum payments are current-statement obligations, not assumed recurring instalments.
   - Do not rank all debts when any balance-bearing account lacks a confirmed rate.

4. Spending analysis
   - Compare category spending month-to-date with the same elapsed period in the previous month.
   - Show three-complete-month averages and a cautious month-end pace estimate where history is sufficient.
   - Detect unusual transaction amounts only with adequate category sample size and robust median/MAD thresholds.
   - An unusual amount is a review prompt, not fraud detection or proof of waste.

5. Cash-flow commitments
   - Show recorded unpaid bills and likely recurring payments separately.
   - Do not combine potentially overlapping bills and recurring candidates into one net forecast.
   - Keep estimates explicitly labelled as estimates.

6. Offline Q&A and model explanations
   - Expand deterministic English Q&A for subscriptions, transfers, debt, spending changes and unusual amounts.
   - Add only new engine-owned insight IDs and numeric evidence keys to Gemini Nano and LiteRT-LM allowlists.
   - Do not send user questions, raw transaction rows, merchant/category labels, notes, provider names, account names, SMS/email content or identifiers to either model.
   - No cloud inference or financial-data upload.

## Validation

- Unit tests for cadence, variable amounts, merchant normalization, transfer pairing/ambiguity, debt payoff math, missing rates, partial-month comparisons, robust outliers, invalid/future/deleted rows and prompt minimisation.
- Android emulator smoke checks verify the new Advisor sections render in both app variants.
- Synthetic 10,000-entry analysis and 5,000-pair statement-transfer performance tests.
- Flutter analyzer, Dart tests, release builds for both AI variants and Android emulator smoke tests.
- No production database migration, merge, release or deployment is authorised by this workstream.


## Validation gate — 30 Dec 2026

The feature branch is stacked on the on-device Advisor foundation. The current branch has been reconciled with `main`, but this exact head must complete analyzer, unit/widget tests, API 24/API 26+ APK builds, and Android 11/Android 14 emulator smoke tests before it is considered merge-ready. Physical-device performance and supported Gemini Nano/LiteRT-LM model validation remain separate release gates. Financial data remains synthetic-only until SQLCipher and encrypted recovery (PR #31) are accepted.


## Current integrated validation gate — 30 Dec 2026

This branch now includes SQLCipher/encrypted recovery, the on-device Advisor foundation, and Financial Intelligence V2. The CI workflow builds both core and Gemini variants, audits their permissions/manifests, and exercises migration plus AI smoke flows. This exact branch head still needs a fresh full CI pass; the previous build failure was caused by the missing LiteRT-LM Gradle dependency, which has now been added to the combined workflow.
