# Physical-device security test plan

Status: prepared for a separate, side-by-side synthetic-data test build. Do not use the user's production app installation or real financial records for these tests.

## Safety rules

- Keep the normal Finance App installation and its data untouched.
- Install only the CI artifact named `finance-app-qa-<run number>`; its package ID is `com.thisara.finance_app.qa`, separate from the production app.
- Use synthetic names, amounts, bills, and photos only.
- Do not uninstall the normal app, clear its storage, or import its backup.
- Do not remove/change the phone's primary screen lock on the user's everyday device. Credential-removal and biometric-invalidation tests belong on a spare test device.
- Do not test production database migration against the user's real database. The CI emulator migration test uses synthetic SQLite data.

## Device and build record

Record:
- Test APK artifact name and SHA-256.
- Git commit SHA.
- Device model and Android version.
- Available free storage before testing.
- Test date and pass/fail result for each section.

## A. First-run SQLCipher and Keystore

1. Install the side-by-side test APK without removing the normal app.
2. Confirm Android has a secure PIN, pattern, or password.
3. Launch the test app and authenticate when prompted.
4. Add two synthetic income/expense records and one synthetic bill photo.
5. Force-stop the test app and reopen it.
6. Confirm the records and bill photo are still available.
7. Confirm the app does not show a blank database or duplicate first-run records.

Expected: the test app opens its own SQLCipher database, wrapped key remains usable after restart, and the bill photo is readable only through the app.

## B. Device authentication and app lock

1. Enable the app lock in the test app.
2. Background the app for more than one minute and resume it.
3. Confirm the app is covered until authentication succeeds.
4. Cancel authentication and confirm the records remain inaccessible.
5. Authenticate successfully and confirm the same records reopen.

Expected: cancelled/failed authentication never exposes the database. The production app remains untouched.

## C. Encrypted backup and recovery

1. Create a synthetic bill photo and a few synthetic records.
2. Save an encrypted backup to a user-selected folder in normal Google Drive.
3. Record the recovery passphrase in a safe test-only location.
4. Verify the backup using the correct passphrase.
5. Verify again with an incorrect passphrase; it must fail without changing local records.
6. Restore the backup into the test app and confirm records and photos are merged.
7. Create a local photo with the same filename but different bytes, then restore again; confirm the local photo is not overwritten and the imported record uses a different filename.
8. Open the encrypted backup file as text; it must not reveal record names, amounts, notes, or photo content.

Expected: authenticated export, verification, and merge restore work without overwriting existing attachments.

## D. App interruption and storage

1. Force-stop the test app during backup creation only if a disposable synthetic backup is being written.
2. Reopen and confirm existing records remain intact.
3. Repeat with low free storage only on the test app and with synthetic data.
4. Confirm the app reports a safe error and does not replace or erase the current database.

Expected: failure does not corrupt existing records. Any orphaned files must be encrypted and unreferenced.

## E. Tests reserved for a spare device

Only on a spare device with no personal financial data:
- remove the device screen lock and confirm the app remains locked;
- change the device credential and confirm the key lifecycle is handled safely;
- add/remove biometrics and confirm the device-credential-bound key remains usable without biometric-enrolment invalidation;
- reboot or force-stop during synthetic migration phases and verify recovery.

Do not perform these tests on the user's everyday device.

## Result submission

Report the APK SHA, device model/Android version, and pass/fail outcome for sections A–D. Do not send the recovery passphrase, synthetic backup contents, or any real financial data.
