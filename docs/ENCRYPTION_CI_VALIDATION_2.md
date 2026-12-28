# Exact-head CI validation

Temporary validation PR for the current SQLCipher, encrypted bill-photo, legacy migration, and encrypted backup restore implementation in PR #24.

This PR exists only to trigger the repository's required pull-request CI against the exact current implementation head. It must not be merged. The authoritative implementation remains PR #24.

Validation must include Flutter dependency resolution, analysis, unit tests, Android release APK compilation, merged-manifest audit, emulator migration integration test, and app smoke test.

No production database is used. No release or deployment is authorised.