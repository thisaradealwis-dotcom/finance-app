# On-device AI runtime strategy

## Three-tier runtime architecture

The financial intelligence engine is always available and remains the authoritative source of every figure, alert and ranking. The app has two Android build variants so the optional Gemini dependency does not raise the minimum Android version for the core application.

| Runtime | Build availability | Minimum Android | Role |
|---|---|---:|---|
| Built-in deterministic engine and offline Q&A | Core and Gemini APKs | API 24 | Always-on calculations, evidence-backed insights and supported rule-based questions |
| LiteRT-LM | Core and Gemini APKs | API 24 | Optional user-selected local generative model; no model is bundled or auto-downloaded |
| Gemini Nano through ML Kit | Gemini APK only | API 26 for the dependency; model inference requires API 34+ and a supported device | Optional on-device explanation of precomputed insights |

### APK variants

- `core`: retains the existing application ID and API 24 minimum. It includes deterministic analysis, offline Q&A and the optional LiteRT-LM runtime.
- `gemini`: API 26 minimum and the same application ID/signing identity as the core build. Only one variant can be installed at a time; installing the Gemini APK updates the core app in place and preserves its private database. It includes the same built-in and LiteRT-LM paths plus the isolated Gemini Nano bridge.
- The Gemini library is compiled only in the Gemini flavor source set. The core activity uses a runtime-neutral interface and reflection, so the API 24 APK has no static ML Kit GenAI class reference.
- The build workflow compiles and emulator-smoke-tests both APK variants. The core APK is tested for upgrade compatibility against previous production APKs, and the Gemini APK is tested as an in-place upgrade over the core APK with a saved financial account to verify that local data survives.

## Runtime selection and limits

- Deterministic Dart calculations are authoritative on every device.
- Gemini Nano is used only in the Gemini APK, on Android 14+ devices, and only when ML Kit reports AVAILABLE or DOWNLOADABLE. Device model, brand or Android version alone is not treated as proof of support.
- Android 11 and unsupported Gemini devices always retain the built-in offline analysis and rule-based Q&A. This is not a generative LLM.
- LiteRT-LM is an optional local runtime on API 24+. The user must choose a trusted `.litertlm` model file using the Android document picker. The app copies it into private local storage, does not fetch it from the internet, and never bundles hundreds of MB of model weights in the APK.
- LiteRT-LM performs conservative RAM and free-storage screening before loading a selected model. Passing screening is not a guarantee that every model fits; model initialization may still fail because model architecture, quantisation, backend and device capability differ.
- The current LiteRT-LM bridge uses the CPU backend. GPU/NPU acceleration is not enabled until target-device benchmarking and backend-specific validation are completed.
- No cloud inference, remote model fallback, or financial-data upload is implemented.

## Financial intelligence boundary

- Deterministic calculations remain authoritative. Gemini Nano and LiteRT-LM may explain a small allowlisted set of engine-generated insight IDs and numeric evidence only.
- The language models cannot calculate or alter balances, decide payment amounts, override deterministic evidence, or execute transactions.
- Current deterministic features include income/expense totals, net cash flow, monthly comparisons, a conservative three-complete-month run-rate, recurring-expense candidates, unpaid commitments, active debt totals and highest-confirmed-interest-rate ordering.
- Recurrence matches are candidates, not confirmed subscriptions. The run-rate is a historical average, not a guaranteed forecast. Debt ranking is not a repayment schedule and is withheld if any active debt account with a balance lacks a confirmed interest rate.
- Offline question answering supports a limited set of explicit finance topics. Unsupported questions receive a scope explanation rather than an invented answer.
- Full budget allocation, personalized debt repayment schedules, recurring transfer detection and Sinhala/Tamil generative Q&A are not part of this v1 implementation.

## Data minimisation and privacy

- Never send raw SMS/email, account/card identifiers, credentials, recovery phrases, database rows, bill images, merchant names, transaction notes or user-entered category labels to a model.
- Both generative bridges accept only allowlisted engine-generated insight identifiers, severities and numeric evidence keys. Arbitrary user questions, merchant text, descriptions and category names are not included in model prompts.
- No prompt/output logging. Financial analysis and inference remain on-device. No financial data is sent to a company-controlled server.
- LiteRT-LM model files are copied to app-private storage. The model picker is user-initiated; no background or automatic model download occurs.

## Validation gates

- CI must pass on the exact PR head: Dart analyzer, Dart tests, both release APK compilations and emulator smoke tests for both variants.
- Main-branch pushes build and test only. Production signing and prerelease publishing require a manual workflow dispatch with the explicit `publish_release=true` input and the repository's `release` environment gate.
- Test the core APK on API 24/Android 11, including upgrade installation and the offline path.
- Test Gemini Nano only on a supported physical Android 14+ device. An emulator cannot establish AICore/model availability or real device performance.
- Test LiteRT-LM with approved model files on representative low-, mid- and high-memory devices. Measure model-load time, first-token latency, generation latency, peak memory, storage, thermal impact, battery use and English/Sinhala output quality.
- The current implementation is an engineering draft, not production-ready until exact-head CI, physical-device tests, model licensing review and security review are complete.

## Dependency and compatibility rationale

- Google ML Kit GenAI Prompt API 1.0.0 requires Android API 26+ and Kotlin 2.0+. It is therefore isolated to the Gemini flavor; no `tools:overrideLibrary` workaround is used.
- LiteRT-LM 0.17.1 is pinned with its compatible Kotlin 2.4 metadata and coroutines 1.11.0 dependency. Flutter 3.50's Kotlin 2.4.20 toolchain supports it. The exact AAR minSdk/ABI compatibility is validated by the Android build; do not assume support from the docs alone. Do not change it to `latest.release` without checking Kotlin metadata, minSdk, ABI and release notes.
- LiteRT-LM model weights are not included in either APK. The user supplies a `.litertlm` file from a trusted publisher. Model licensing and provenance must be checked before recommending a particular model.
- ML Kit GenAI Additional Terms of Service apply to the Gemini flavor. The app must maintain a clear user-facing disclosure that inference is on-device and subject to AICore/device availability.
- Official dependency references: [ML Kit Prompt API setup](https://developers.google.com/ml-kit/genai/prompt/android/get-started) and [LiteRT-LM Kotlin API](https://github.com/google-ai-edge/LiteRT-LM/blob/main/docs/api/kotlin/getting_started.md).


## Current integrated validation gate — 30 Dec 2026

The Advisor foundation is now stacked on the SQLCipher/encrypted-recovery workstream. CI builds an API 24 core APK and an API 26+ Gemini APK, pins LiteRT-LM 0.17.1 with Kotlin 2.4.x and coroutines 1.11.0, audits both merged manifests, and runs Android 11/Android 14 emulator smoke tests. Weekly background SMS scanning remains disabled; only foreground user-initiated reads are available. Do not enable family sharing or use real financial data until encrypted recovery and device validation gates pass.
