# Exact-head CI validation 9

Re-run full release build, emulator migration, and update smoke tests after preserving AndroidX WorkManager/Room generated constructors in the R8 rules. The previous emulator run proved the migration integration tests pass, but the app crashed on update because the CI workflow overwrote the ProGuard file and omitted WorkManager keep rules.
