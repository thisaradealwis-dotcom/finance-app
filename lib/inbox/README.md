# Inbox

Owns financial evidence intake and review: Android SMS capture/import, SMS staging, manually imported email content/files, local email parsing and rules, bank/card statement import, and review screens.

The existing SMS, email-import and statement services/parsers and their screens have been relocated under `lib/inbox/`. Their tests are grouped under `test/inbox/`. Email import is manual/local only: no Gmail API, mailbox scanning, Apps Script, Google Drive dependency or external AI processing is permitted.

Inbox evidence is not a ledger transaction until the user reviews and confirms it.
