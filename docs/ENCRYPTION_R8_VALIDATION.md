# Release R8 validation

Trigger a clean CI run after adding AndroidX WorkManager and Room keep rules to the generated release ProGuard configuration. The prior run passed all four emulator migration integration tests, then exposed a release-only WorkManager generated database constructor removal during update smoke test.
