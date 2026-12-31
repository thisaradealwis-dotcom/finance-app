# Direct Gmail read-only integration

## Product decision

The Product Owner has approved offering both email ingestion methods in Finance App:

1. Direct Gmail synchronisation, initiated by the user.
2. Google Apps Script export/import, retained as an alternative.

The user chooses either method or may use both. Both methods feed the same local review and import pipeline. Manual paste and Android Share-to-App remain fallbacks.

## Scope and operating model

- Android-only direct Gmail connection for the signed-in Google account.
- Explicit Google authorisation using the least-privilege Gmail read-only scope:
  `https://www.googleapis.com/auth/gmail.readonly`.
- User-triggered synchronisation only. No arrival-triggered polling, background mailbox scanning, or automatic hourly sync.
- User can select a bounded date range and approved sender groups. Start with the existing sender/template allowlist.
- Retrieve message metadata and text needed by the local parser. Fetch PDF attachments only for recognised statement/document messages or after user selection.
- Reuse the existing deterministic local email templates, sender approvals, duplicate detection, transaction-date confirmation, liability matching and explicit-save flow.
- Direct Gmail and Apps Script exports must use the same internal message/attachment model so that classification behaviour does not diverge.
- Downloaded message bodies and attachment bytes are processed on-device. Statement PDFs are passed to the existing in-memory PDF path; plaintext statement files must not be written to app cache or external storage.
- The direct Gmail path must work without a network connection for already-imported records; synchronisation itself necessarily requires internet access.

## OAuth and token security

- Do not request Gmail modify, send, compose, or full-mailbox management scopes.
- Do not ask the user for a Gmail password or Google app password.
- Use Google's supported OAuth authorisation flow and short-lived access tokens. Never embed a client secret in the Android app.
- Do not persist access or refresh tokens in plaintext preferences, logs, crash reports, database records, backups, or repository files.
- Prefer an in-memory access token for each user-triggered sync. If token caching is required by the selected Google SDK, use its supported secure lifecycle and provide disconnect/revoke controls.
- Disconnect must clear local account metadata and cached authorisation state. It must not delete Gmail messages.
- Never upload email bodies, attachments, statement contents, transaction data, or credentials to a third-party server or AI service.
- Keep the app's encrypted SQLCipher database and Android Keystore key boundary unchanged.

## Gmail retrieval pipeline

1. User opens More → Email bills & receipts → Email source.
2. User selects Direct Gmail and taps Connect.
3. Google consent screen requests Gmail read-only access.
4. User chooses date range and sender groups, then taps Sync now.
5. App lists matching messages using Gmail search queries; paginate with bounded page sizes.
6. Fetch only required message headers/body parts. Decode MIME safely with strict size limits.
7. For attachments, validate MIME type, declared size, actual downloaded size, filename and PDF signature. Reject executable or unsupported content.
8. Pass message text through existing sensitive-content filters before review. Do not retain unsafe subjects or bodies.
9. Parse messages using the existing deterministic templates and approved local sender rules.
10. Download statement PDFs only to memory and pass them to the existing local PDF parser. Ask for a PDF password inside the app; never request it in chat or store it by default.
11. Present extracted records and statement totals for review. No record is written until the user confirms.
12. Store accepted records in the encrypted local database with stable source fingerprints for idempotency.

## Credit-card statement accounting requirements

The statement parser/review model must keep separate fields for:
- Statement issuer and card nickname/last four digits only where needed for user selection.
- Statement period, statement date and payment due date.
- Previous balance, purchases/debits, payments/credits, fees, interest, instalments, closing balance, minimum payment and available credit when explicitly present.
- Individual transaction date, posting date, merchant/description, amount, currency and refund/credit indicator.

Accounting controls:
- Card purchases are expenses when imported from the card statement.
- A bank-account payment to the credit card is a liability settlement/transfer, not a second expense.
- Match the bank debit to the card payment using amount/date/reference and require review when ambiguous.
- Do not infer a missing due date, transaction date, amount, or balance.
- Reconcile statement arithmetic before offering a statement for import. Surface mismatches instead of silently adjusting values.
- Never store full card numbers, CVV, PIN, OTP, account passwords or authentication content.

## Apps Script alternative

- Keep the existing Apps Script exporter source and ownership with its assigned maintainer. ChatGPT must not modify `tool/email_export/Code.gs`, `README.md`, or `appsscript.json` without coordination.
- The app-side importer, schema validation, review, local parsing and accounting safeguards remain ChatGPT-owned.
- Keep a clear warning: the current Apps Script → Drive transfer contains plaintext financial export files and PDFs in the user's Google Drive; this path is not end-to-end encrypted by Finance App.
- Never describe the Apps Script path as offline or end-to-end encrypted.
- User can choose Apps Script import without connecting Gmail directly.

## Android network permission decision

The encrypted integration manifest currently removes `android.permission.INTERNET`. The direct Gmail feature requires network access. Reintroduce internet permission only in the direct-Gmail implementation branch, document the permission in the app privacy screen, and keep all non-Gmail processing local. Add a manifest audit that verifies the app requests internet only for the documented direct Gmail feature and does not add broad storage or contacts permissions.

## Required Google Cloud configuration gate

Implementation cannot be fully exercised until the Product Owner configures a Google Cloud project:
- Enable Gmail API.
- Configure OAuth consent screen and publish/test-user settings.
- Register the Android OAuth client for the exact application ID and signing certificate SHA-1 fingerprints (debug and release).
- Provide the public client configuration required by the chosen Android OAuth library. No client secret belongs in the app.
- Verify the Gmail read-only scope and test the consent, account selection, cancellation, expiry, disconnect and revocation paths.

Do not commit credentials, client secrets, access tokens, refresh tokens or private user data. Use synthetic messages and synthetic PDF fixtures in CI.

## Acceptance criteria

- User can select Direct Gmail, Apps Script import, or both.
- Direct Gmail connect/cancel/disconnect works and requests only Gmail read-only access.
- Sync is user initiated, bounded, paginated, resumable after transient errors and idempotent.
- Only selected/allowlisted financial messages and attachments are fetched.
- HTML/MIME parsing, attachment validation, size limits, sensitive-content filtering and duplicate detection have tests.
- Bank and credit-card PDF statements are parsed locally, including password-protected PDFs, without writing plaintext PDFs to disk.
- Credit-card purchases, refunds, repayments, balances and due dates are not conflated.
- Every proposed transaction is reviewed before saving.
- Apps Script v1 and v3 import formats continue to work through the same review pipeline.
- Offline import and processing of already-downloaded files remains available.
- Exact-head Flutter tests, Android build, manifest audit and emulator tests pass; physical-device OAuth and PDF checks are recorded before release.

## Current known limitations

- Direct Gmail OAuth, message listing, attachment retrieval and account controls are not yet implemented by this design document.
- Google Cloud OAuth client registration and signing fingerprints are external setup gates.
- Apps Script exports remain plaintext in Drive until the exporter is redesigned to encrypt before upload.
- A PDF password cannot decrypt a PDF that uses unsupported encryption or malformed/corrupt content; the app must report this without retaining the password or document bytes.
