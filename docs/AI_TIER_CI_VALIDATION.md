# Three-tier AI CI validation

Temporary validation marker for PR #36 at exact implementation head `98136b537ababece2a4b0e6031b4e036f0008689`.

CI must validate:
- API 24 core APK and API 26 Gemini APK minSdk values and shared app identity.
- Core-to-Gemini update retains saved local financial data.
- Gemini reflection bridge is present only in Gemini flavor.
- Dart analyzer and tests.
- Core APK on Android 11 emulator and Gemini APK on Android 14 emulator.
- Main pushes do not auto-sign or auto-publish; release requires manual dispatch with explicit publish approval.

Do not merge this temporary validation PR. PR #36 is authoritative.
