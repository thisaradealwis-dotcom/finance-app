# On-device Financial Advisor — V1 implementation plan

## Product boundary
The advisor analyses only data explicitly stored or imported into this app. All processing of financial records must remain on-device. No financial record, prompt, model context, or generated insight may be sent to a company server or third-party AI endpoint.

## V1 architecture
1. Deterministic financial analysis engine: auditable arithmetic and rules over entries, dues and financial accounts.
2. Evidence-backed insight objects: every insight has a stable ID, severity, confidence and numeric evidence.
3. Data-quality and coverage layer: clearly identifies missing months, missing interest rates, absent debt records and unverified balances.
4. Advisor UI: presents snapshot, insights, evidence, limitations and user-confirmed actions.
5. Later on-device language layer: optional local model may explain approved insight objects in plain language. It must not invent figures or override deterministic calculations.

## V1 insight scope
- Recorded income, expenses, net cash flow and savings rate.
- Negative/positive cash-flow observations.
- Month-on-month spending comparison.
- Largest expense category.
- Unpaid commitments due within 30 days.
- Outstanding balances from active recorded accounts.
- Explicit data limitations and low-coverage warnings.

## Safety rules
- Exclude deleted transactions.
- Do not equate cash flow with bank balance or net worth.
- Do not infer an obligation from an uncertain transaction.
- Never recommend a payment amount unless cash-flow, due commitments and required debt minimums are sufficiently complete.
- Do not initiate transfers, payments, account changes or automatic edits.
- No cloud AI or external API.
- No raw SMS/email body, account/card numbers, credentials, recovery phrases or secrets in model context or logs.
- Users can inspect the numeric evidence behind each insight.
- Label observations as estimates based on recorded data, not verified financial advice.

## Model/runtime decision
Keep V1 deterministic and dependency-free. Evaluate LiteRT-LM only for an optional on-device explanation layer after the deterministic engine and target-device benchmarks are stable. Google's current Android guidance positions LiteRT/LiteRT-LM as the current on-device model runtime; MediaPipe LLM Inference is in maintenance-only mode. Device capability, model size, memory, battery, offline behaviour and Android 11 compatibility must be benchmarked before bundling a model.

## Acceptance criteria
- Unit tests cover empty ledger, deleted rows, zero income, negative cash flow, month comparison, unpaid due dates and missing debt metadata.
- Results are reproducible for a fixed as-of date.
- No network permission or network client is added for the advisor.
- Every insight exposes numeric evidence and a confidence value.
- UI never describes local arithmetic as generative AI.
- User can see data limitations and verify underlying records.
