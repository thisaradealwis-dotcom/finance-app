# On-device AI runtime strategy
- Every Android version uses the deterministic Dart financial intelligence engine as the authoritative source of figures and alerts.
- Android 14+ devices may use Gemini Nano through ML Kit GenAI only when the exact device reports AVAILABLE or DOWNLOADABLE and download succeeds. Android version/brand alone is insufficient.
- Android 11 and unsupported devices retain the deterministic offline advisor. A small separately downloaded local model is optional future work after RAM, storage, thermal, battery and language-quality benchmarks.
- No cloud fallback. LLMs may explain approved insight objects only; they cannot calculate balances, decide payment amounts, override evidence or execute transactions.
- Google currently documents custom Gemini Nano generation for Android 14/API 34+ and a finite supported-device list. Galaxy A50 on Android 11 is not a supported target.
- Never send raw SMS/email, account/card identifiers, credentials, recovery phrases, database rows or bill images to a model. No prompt/output logging.
- Do not add Firebase AI Logic, remote inference or network telemetry for the advisor.
