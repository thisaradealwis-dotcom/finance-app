# Inbox

Owns financial evidence intake and review: Android SMS capture/import, SMS staging, manually imported email content/files, local email parsing and rules, bank/card statement import, and review screens.

The existing SMS, email-import and statement services/parsers and their screens have been relocated under `lib/inbox/`. Their tests are grouped under `test/inbox/`. The app imports email files by hand and never connects to a mailbox or Google Drive. Product Owner exception (2027-01-01): the user may optionally run their own Google Apps Script (`tool/email_export`) to copy finance emails into their own Drive. No Gmail API in the app and no Gemini or other external AI.

Inbox evidence is not a ledger transaction until the user reviews and confirms it.
