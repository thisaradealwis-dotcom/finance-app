# On-device AI runtime strategy

## Two runtime paths, one safety boundary

- Every Android version uses the deterministic Dart financial intelligence engine as the authoritative source of figures, alerts and recommendations.
- Android 14+ devices are eligible for Gemini Nano through Google's ML Kit GenAI Prompt API only when the API reports the model as available/downloadable on that exact device. Android version alone is not sufficient.
- Unsupported devices use the built-in deterministic advisor. A separately installed/downloaded, opt-in small local language model may later be enabled on Android 11+ only after RAM, storage, thermal and battery benchmarks pass. No cloud fallback is permitted.
- The language model may explain precomputed insight objects; it cannot calculate balances, decide payment amounts, execute actions, or override evidence.
- If no model is available, the advisor remains fully functional through templates and deterministic rules.

## Gemini Nano requirements

Google's current ML Kit documentation lists Android 14 (API 34)+ for custom generation/agent access and a finite supported-device list. The API exposes AVAILABLE, DOWNLOADABLE and UNAVAILABLE states. The app must query runtime availability and must not infer support from the OS or brand. The Samsung Galaxy A50 on Android 11 is not a supported Gemini Nano target.

## Android 11 fallback

Keep the baseline advisor lightweight and fully offline. Evaluate a small quantized model through a maintained Android runtime only as an optional explanation layer. Do not bundle multi-gigabyte weights in the APK. Downloading a model, if offered, must be an explicit user action, show size and storage requirements, verify the artifact, and allow removal. If device memory is insufficient, fall back to deterministic text.

## Data minimisation

Only pass aggregated insight IDs, numeric evidence, currency, date ranges and user-approved labels to a local model. Never pass raw SMS/email content, full account/card identifiers, passwords, OTPs, recovery phrases, database rows or bill images. Do not log prompts or model outputs containing personal financial data.

## No cloud AI

Do not add Firebase AI Logic, remote inference, telemetry containing financial data, or INTERNET permission for advisor inference. The app's AI setting must clearly show the selected runtime and that all inference is local.
