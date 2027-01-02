# T02 — Secure SMS Staging and Encrypted Data Handling

**Status:** Implementation in progress until CI and task-level verification pass.  
**Base:** approved `main` at `8f619ead95c7b7e57c96d6993e9bd80e3b08259c`.  
**Branch:** `task/T02-secure-sms-staging`.

## Security boundary

- The periodic worker remains user-enabled and weekly; no SMS receiver or immediate message-arrival scan is introduced. The worker re-checks the saved opt-in at execution time, so an already-enqueued one-time request cannot bypass a later opt-out. Provider query failures are retried rather than recorded as successful scans.
- The worker reads candidate messages from Android's SMS provider, rejects security/authentication content before staging, and retains only a masked sample plus minimum metadata. The masker preserves the monetary amount required for parsing while removing URLs, email addresses, phone numbers, long numeric identifiers and alphanumeric references.
- Each staged candidate is encrypted independently with AES-256-GCM. The AES key is wrapped with RSA-OAEP-SHA-256; the RSA private key is non-exportable and held in Android Keystore.
- The worker receives only the public key. It never opens the primary SQLCipher database and never receives the SQLCipher DEK.
- Envelopes are written atomically under Android `noBackupFilesDir`, not into a SQLite staging database. Each concurrent worker gets a unique temporary file; stale interrupted writes are cleaned without deleting another active worker's file. The final opt-in check, completion-marker check and rename are serialized with foreground completion/clear operations. Hash-only completion markers prevent reviewed or imported SMS from being staged again during later weekly scans; markers expire after the worker's ten-day source window. Disabling weekly capture clears encrypted message copies and temporary files but retains hash-only completion markers briefly, preventing recent reviewed messages from being staged again if capture is re-enabled.
- Decryption is available only through a foreground Android method channel after the app-lock session has been authenticated. The native channel independently rejects reads, completion and clearing while locked, and expires the authenticated staging session after a background pause of 60 seconds when app lock is enabled. Authentication-tag failures, wrong keys and malformed versions fail closed; unreadable files are retained for recovery.
- Candidate SMS data is not auto-booked. Existing user review/confirmation behaviour remains in place. The SMS screen's waiting indicator counts both legacy SQLCipher pending rows and encrypted staging envelopes.

## Legacy staging migration

The former `sms_queue.db` may exist on devices upgraded from earlier builds. Migration is attempted immediately after the encrypted primary database opens, and retried when pending SMS is next accessed if the first attempt fails. The migration drains its masked rows into the SQLCipher primary database and then removes the old database and its journal/WAL/SHM files. New worker versions never create or write this file. The app's generated manifest disables Android backup, and new envelopes are stored in `noBackupFilesDir`.

## Tests and evidence

- JVM crypto tests cover round-trip encryption, absence of plaintext in the envelope, AES-GCM tamper rejection, wrong RSA private key rejection, malformed envelope rejection and version rejection. Android unit tests cover atomic staging writes, interrupted temporary-file cleanup, opt-out before publication, duplicate IDs, durable completion markers, access-policy timeouts, obfuscated OTP patterns and masking of synthetic numeric/alphanumeric references, email addresses and phone numbers. An Android emulator instrumentation test also exercises RSA-OAEP/AES-GCM with the actual Android Keystore provider and verifies key reuse. The pre-staging filter rejects English, Sinhala and Tamil credential/security wording and code-like authentication messages.
- Flutter queue migration tests verify successful drain and deletion of the legacy plaintext queue file, and prove that a failed target write leaves the legacy source intact for a safe retry.
- CI must run the Android unit tests, Flutter analyzer/tests, release APK build, no-INTERNET permission check and emulator smoke test.
- No real SMS, statement, credentials or private financial data is used in tests.

## Scope exclusions

No primary database schema/key change, no new cryptographic library, no internet permission, no server, no cloud staging, no automatic ledger booking, and no change to the approved local-only architecture.
