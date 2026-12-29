# On-device AI runtime strategy

## Runtime selection
- Every Android version uses the deterministic Dart financial intelligence engine as the authoritative source of figures, rankings and alerts.
- Android 14+ devices may use Gemini Nano through ML Kit GenAI only when the exact device reports AVAILABLE or DOWNLOADABLE and the model download succeeds. Android version or brand alone is insufficient.
- Android 11 and unsupported devices use the built-in offline analysis and structured question-answering service. This is deterministic/rule-based, not a generative language model.
- A separately downloaded LiteRT-LM model remains a future optional enhancement. Do not enable it until model licensing, model integrity, memory use, storage use, latency, thermal impact, battery impact and English/Sinhala quality are benchmarked on target phones. Never bundle a multi-hundred-megabyte model in the APK.
- There is no cloud AI fallback.

## Financial intelligence boundary
- Deterministic calculations remain authoritative. Gemini Nano may explain a small allowlisted set of engine-generated insight IDs and numeric evidence only.
- The model cannot calculate balances, change figures, decide payment amounts, override evidence or execute transactions.
- Current deterministic features include income/expense totals, net cash flow, monthly comparisons, a conservative three-complete-month run-rate, recurring-expense candidates, unpaid commitments, active debt totals and highest-confirmed-interest-rate ordering.
- Recurrence matches are candidates, not confirmed subscriptions. The run-rate is a simple historical average, not a guaranteed forecast. Debt ranking is not a repayment schedule and is withheld if any active debt account with a balance lacks a confirmed interest rate.
- Offline question answering supports a limited set of explicit finance topics. Unsupported questions receive a scope explanation rather than an invented answer.
- Do not describe the Android 11 implementation as a generative LLM.

## Data minimisation and privacy
- Never send raw SMS/email, account/card identifiers, credentials, recovery phrases, database rows, bill images, merchant names, transaction notes or user-entered category labels to a model.
- Gemini prompt context contains only allowlisted insight identifiers, severities and numeric aggregates. No prompt/output logging.
- All financial analysis and offline question answering run locally. No financial data is sent to a company-controlled server.
- Do not add Firebase AI Logic, remote inference or network telemetry for the advisor.

## Validation gates
- CI must pass on the exact PR head, including analyzer, Dart tests, release APK compilation and emulator smoke test.
- Test Gemini Nano only on a supported physical Android 14+ device; an emulator cannot establish model availability or real device performance.
- Test the Android 11 offline path on the actual target phone, including memory pressure and large-ledger performance.
- The current implementation is not production-ready until exact-head CI and device validation are complete.

## Compatibility decision still required
- The current Flutter-generated Android app declares minSdk 24. ML Kit GenAI Prompt API 1.0.0 declares minSdk 26.
- Do not use tools:overrideLibrary to bypass this requirement. That could allow installation on unsupported Android versions and lead to runtime failure.
- To ship Gemini Nano in the same APK, the Product Owner must approve raising the app minimum to API 26 (Android 8.0). Android 11 remains supported. This would exclude API 24–25 devices.
- The alternative is to keep the base app at API 24 and build/distribute a separate Gemini-enabled variant or dynamic feature. That is a larger release and testing change.
