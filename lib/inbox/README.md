# Inbox module

Owns financial evidence intake and review: Android SMS scan/import, SMS staging, manually imported email files, local email parsing/rules, bank/card statement import, evidence classification and reconciliation review.

Existing code to relocate without behaviour changes: SMS, email and statement services/parsers plus their screens.

Local-only rule: no direct Gmail API, cloud mailbox scanning, Apps Script dependency, Google Drive dependency or external AI processing. Only user-selected local files and on-device SMS access are in scope. Migration is pending.
