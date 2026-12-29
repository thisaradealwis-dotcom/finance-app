# Phase 2 — SQLCipher and Android Keystore proof of concept

Status: implementation branch; disposable proof of concept only. This is not a production encryption rollout.

## Authority and boundary

The Product Owner explicitly authorised ChatGPT to implement this milestone on `shared/phase2-sqlcipher-keystore-poc`. The existing production `finance.db`, schema, backups, app data, and signing configuration are out of scope. The POC uses synthetic data under the app cache directory and a dedicated Android Keystore alias. It must not be merged until reviewed and approved by the Product Owner.

## Baseline

At the audited baseline, `Store.open()` opens `finance.db` using ordinary `sqflite`. It is not SQLCipher-encrypted. The existing app-lock flow is separate from database-key protection. No POC code in this branch is wired into `Store.open()`.

## Proposed POC design

- SQLCipher for Android Community Edition replaces Android's SQLite engine only inside the isolated test harness. The POC creates a disposable synthetic database and proves that the on-disk file is not a plaintext SQLite database, that the correct key reopens it, and that an incorrect key is rejected.
- A random 256-bit database encryption key (DEK) is generated in memory. The proposed Android Keystore AES-256-GCM wrapping key is non-exportable and requires recent device authentication. The DEK is intended to be wrapped by this key; neither key may be persisted in preferences or logs.
- A secure device PIN, pattern, or password is a hard prerequisite. Missing device credential must fail closed. Key invalidation or unavailability must result in a locked/unavailable state, never a plaintext fallback or silent key regeneration.
- The Android Keystore key is device-bound. It is not a recovery mechanism. Cross-device recovery requires a separately designed user recovery passphrase/key envelope and remains outside this POC.
- Migration feasibility is tested only with disposable synthetic SQLite files. Source remains untouched; target writes are transactional and rollback is verified. No production database migration is included.

## Implemented in this branch

- `Phase2SqlCipherPoc`: creates an isolated encrypted database under cache.
- `Phase2KeyManager`: creates/loads a device-authentication-bound Keystore key and exposes AES-GCM DEK wrap/unwrap operations. A non-secret provisioned marker prevents silent replacement if the Keystore alias disappears; only an explicit debug POC reset clears it.
- Android instrumentation tests: encrypted file signature, correct-key reopen, wrong-key rejection, integrity check, Keystore authentication requirement or missing-credential fail-closed behaviour, and synthetic migration/rollback.
- Separate CI workflow: builds a disposable Android host and runs the instrumentation tests on API 34 emulator. It does not use production signing secrets or publish an APK.

## Required manual device tests before go/no-go

1. Record Android model, OS/API level, security patch, lock type and whether strong biometric is enrolled.
2. Download the `phase2-poc-debug-apk` artifact and install it. It uses the separate package ID `com.thisara.finance_app.poc`, so it has its own app data directory and cannot open the normal app's database. Open **Phase 2 Crypto POC** from the app drawer. With a secure device credential configured, press **Authenticate and test Keystore key**; authenticate through Android's device-credential prompt; wrap and unwrap a synthetic DEK; verify the on-screen PASS result. Use **Simulate missing Keystore key** to prove a lost alias is not silently regenerated; use **Reset POC envelope and POC key** only to restart the disposable experiment.
3. If the launcher entry is unavailable, use `adb shell am start -a com.thisara.finance_app.PHASE2_POC` to open the isolated test activity.
4. Force-stop and restart the POC app; verify the key remains usable only after the required authentication event.
5. Remove the device screen lock; verify key use fails and the POC refuses to generate a replacement key or open any encrypted database.
6. Change the device credential; verify the exact behaviour on each supported Android version. Record whether the key remains valid or is invalidated; do not infer this from API documentation alone.
7. Enrol a new biometric; verify the configured invalidation behaviour.
8. Reboot and repeat authentication/key use.
9. Test unavailable/invalidated Keystore states; verify no plaintext fallback and no automatic key regeneration.
10. Repeat on at least one API 23–29 device/emulator and API 30+ device/emulator where available. API 23 is the SQLCipher Android minimum; this is not yet the app's supported-device decision.

## Acceptance gates

- SQLCipher build and emulator instrumentation tests pass.
- Encrypted file does not contain the ordinary SQLite header; correct key succeeds; wrong key fails; integrity check returns `ok`.
- Keystore key metadata confirms user authentication is required; absence of secure device credential fails closed.
- Manual authentication, reboot, credential change/removal, biometric enrolment and invalidation results are recorded.
- Synthetic migration proves target integrity, transaction rollback and untouched source.
- Dependency licensing, ABI coverage, APK size impact, API compatibility and minSdk implications are documented.
- Product Owner receives a go/no-go recommendation. Passing emulator tests alone does not authorise production migration.

## Known limitations at this checkpoint

- The POC is deliberately not integrated with the existing `sqflite` Store.
- The automated emulator has no guaranteed configured device PIN; it validates fail-closed behaviour in that state. A debug-only manual test activity is excluded from release builds and exercises authenticated AES-GCM DEK wrap/unwrap after Android device-credential confirmation. Complete this test on a physical device with a secure credential.
- Device credential changes, biometric invalidation, StrongBox availability and OEM-specific behaviour require physical-device evidence.
- The POC does not implement recovery-passphrase wrapping, encrypted Drive backup, attachments, production key rotation or family/workspace keys.
