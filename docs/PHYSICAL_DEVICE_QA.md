# Physical-device QA for the encryption build

## Safety boundary

Use only the isolated QA APK artifact from the pull-request Actions run.

- QA package ID: `com.thisara.finance_app.qa`.
- It has a separate Android application sandbox, database path, app preferences, and Android Keystore namespace.
- It does not upgrade or read the production app installation.
- The APK uses a temporary CI signing key. To install a later QA artifact, uninstall the previous QA app first; do not uninstall the production app.
- Use synthetic transactions and test photographs only. Do not enter real financial information.
- Do not install the ordinary PR APK for this test; install the artifact named `finance-app-qa-...`.

## Test sequence

1. Confirm the phone has a PIN, pattern, or password configured.
2. Install and launch the QA APK. Confirm Android asks for device authentication before the database opens.
3. Create a synthetic income or expense and attach a test photograph.
4. Force-stop the QA app, reopen it, authenticate, and confirm the transaction and photograph remain readable.
5. Create an encrypted backup with a unique test recovery passphrase. Save it to a user-visible location such as Downloads.
6. Verify the backup, then restore/merge it. Confirm the app reports success and the transaction remains intact.
7. Try verifying a copy of the backup with an incorrect passphrase; it must fail without changing local records.
8. Restart the phone and repeat the unlock/read check.

## Report back

Record the phone model, Android version, whether the credential prompt appeared, approximate unlock time, backup/restore result, and any error message. Do not send the recovery passphrase or backup file through chat.

## Not yet authorised by this checklist

This QA APK is not a production release. It does not authorise merging, publishing, or migrating the production app's existing financial database. Those actions remain gated by the technical readiness criteria documented in PR #31. The Product Owner's approval for the merge and encryption migration has already been recorded.
