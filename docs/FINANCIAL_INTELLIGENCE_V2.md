# Workstream 9 — Financial Intelligence

## Objective

Turn the existing local ledger, statement links, bills and financial-account records into a useful, explainable financial picture. All calculations remain deterministic and on-device. Gemini Nano and LiteRT-LM may classify a user's natural-language question into a fixed, allowlisted intent; they never calculate balances, classify transactions automatically, or execute payments.

## Data sources and boundaries

- Canonical transactions: active `Entry` records.
- Statement reconciliation: `Link` records. Only `status == transfer` is treated as a confirmed transfer; unconfirmed `ask`, `matched` or `added` lines remain review candidates.
- Commitments: unpaid `Due` records.
- Debt and card balances: active `financial_accounts` rows.
- No schema migration is required for this workstream. No transaction, statement, SMS or account data is changed by analysis.
- Deleted and future-dated entries are excluded. Invalid dates are reported and excluded.
- Stored merchant names, notes, categories, provider names and account names are never appended to model prompts. The only user-supplied text passed to a local model is the current question; the user may naturally mention a category or merchant in that question.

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

6. Offline Q&A and on-device language models
   - The deterministic question service handles supported intents first. It is expanded with everyday English wording and local Sinhala/Tamil category matching.
   - Gemini Nano is accessed through ML Kit GenAI Prompt API and Android AICore. The app checks availability and offers an explicit download action when the device reports the model as downloadable. The app minimum Android API is 26, matching ML Kit GenAI Prompt's declared minimum. No manifest override is used. Gemini Nano still requires a supported AICore device; LiteRT-LM and deterministic Q&A run on compatible API 26+ devices. Gemini Nano itself remains limited to supported AICore devices.
   - LiteRT-LM is accessed through the Kotlin Engine API. The user imports a trusted `.litertlm` file from local storage; the file is copied into the app's private files directory and loaded on-device. No model is bundled in the APK or downloaded by this app.
   - If deterministic parsing cannot confidently identify a question, the selected available local model receives only the current question text and a fixed intent-classification instruction. No ledger rows, balances, transaction identifiers, account names, merchant history, categories, notes, SMS/email content or statement data are included in the prompt.
   - Model output is parsed against a fixed allowlist. A proposed category is accepted only if it exactly matches a category already present in the local ledger. Invalid or unknown output is rejected.
   - The model does not calculate amounts, classify transactions, make payments or change records. All financial values and answers are produced by the deterministic Dart services using local data.
   - If neither model is available or inference fails, recognised deterministic questions continue to work and unknown questions return a safe fallback. Weekly, quarterly, yearly and custom date-range totals are explicitly reported as unsupported rather than answered with all-time figures.
   - No cloud inference or financial-data upload is used. The user question itself is processed locally by Gemini Nano/AICore or the imported LiteRT-LM model.

## Validation

- Unit tests for cadence, variable amounts, merchant normalization, transfer pairing/ambiguity, debt payoff math, missing rates, partial-month comparisons, robust outliers, invalid/future/deleted rows and prompt minimisation.
- Android emulator smoke checks verify the single combined APK starts and the native AI bridge reports safe runtime availability; Gemini Nano availability is device-dependent and a missing LiteRT-LM model must fail safely.
- Synthetic 10,000-entry analysis and 5,000-pair statement-transfer performance tests.
- Flutter analyzer, Dart tests, the combined APK release build, merged-manifest/permission audit and Android API 26 emulator smoke tests. The API 26 emulator validates minimum-SDK installation and the unavailable-AICore fallback.
- No production database migration, merge, release or deployment is authorised by this workstream.


## Validation gate — 30 Dec 2026

The feature branch is stacked on the on-device Advisor foundation. The current branch has been reconciled with `main`, but this exact head must complete analyzer, unit/widget tests, the minSdk 26 combined APK build and Android API 26 emulator smoke test before it is considered merge-ready. Physical-device performance and supported Gemini Nano/LiteRT-LM model validation remain separate release gates. Financial data remains synthetic-only until SQLCipher and encrypted recovery (PR #31) are accepted.


## Current integrated validation gate — 30 Dec 2026

This branch now includes SQLCipher/encrypted recovery, the on-device Advisor foundation, and Financial Intelligence V2. The CI workflow builds one APK containing the Gemini Nano and LiteRT-LM runtime integrations, audits its permissions/manifests, and exercises Android startup and AI fallback flows. This exact branch head still needs a fresh full CI pass; the previous build failure was caused by the missing LiteRT-LM Gradle dependency, which has now been added to the combined workflow.


## On-device model integration — 31 Dec 2026

- Added the Android method-channel bridge for Gemini Nano and LiteRT-LM.
- Gemini Nano availability, explicit model download, and local text generation use ML Kit GenAI Prompt API 1.0.0.
- LiteRT-LM uses the Kotlin Engine API. A user-selected `.litertlm` file is copied atomically into private app storage, loaded and smoke-tested with a local inference before replacing the previous model; inference reuses the loaded engine until the selected model file changes.
- The Advisor now tries deterministic parsing first and invokes an available local model only when the question is not confidently recognised.
- Model output is limited to approved intent names and locally verified category names. The model never supplies financial amounts.
- Added unit tests for model-intent allowlisting, malformed output rejection, local category grounding, everyday question wording and Sinhala category matching.
- Advisor question handling now resolves short "what about this month/last month?" follow-ups against the immediately previous question, returns both income and expenses for combined questions, answers income-only/expense-only month questions precisely, and asks for clarification when multiple categories are named.
- Daily, weekly, quarterly, yearly and exact/custom date-range questions are explicitly rejected until those periods are implemented; the Advisor must not silently return all-time totals for narrower questions.
- This implementation is not considered validated until the latest Android CI run passes and device-level Gemini Nano / LiteRT-LM inference has been exercised on supported hardware. Emulator tests can validate channel/build/fallback behavior but cannot prove that Gemini Nano is available on every handset.


## LiteRT-LM Android smoke-test fixture

- Android instrumentation downloads a pinned Apache-2.0 LiteRT Community Qwen3-0.6B INT4 no-thinking model from a fixed model-repository commit. The .litertlm fixture is not bundled in the app or shipped to users.
- The test copies the fixture into the debug POC app's private storage, initializes the production AdvisorAiBridge, runs its structured model smoke test, then performs a second local inference and requires a non-empty response.
- The emulator test uses the CPU backend and 4 GB AVD memory. The fixture is removed after the test.
- The test verifies LiteRT-LM runtime/model compatibility on the CI emulator; physical-device latency, memory pressure and thermal behaviour remain separate acceptance tests.