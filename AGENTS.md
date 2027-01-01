# Finance app: working rules

Read this before any work. The approved plan is kept by the Product Owner.

## Roles
- **Product Owner (Thisara):** scope, approvals, acceptance, merges and releases.
- **Developer (ChatGPT):** implements and tests one task at a time.
- **Project Manager (Claude):** defines tasks, reviews pull requests, checks test evidence.

## Rules
- Finish and test one task before starting another. One task, one pull request, from the latest `main`.
- No direct pushes to `main`. No stacked branches. No merge or release without the Product Owner's approval.
- A database change needs a short proposal and approval first.
- Do not weaken or skip tests.

## Architecture: local only
- No servers, cloud databases, cloud sync, internet permission or external AI.
- Named exception (Product Owner, 1 January 2027): the optional script in `tool/email_export` runs in the user's own Google account and saves to their own Drive. The app never connects to Google.

## Money rules
- A credit card purchase is spending. Paying the card is not spending.
- Moving money between own accounts is not income or spending.
- A refund reduces the original spending.
- Importing the same data again adds nothing.

## Data safety
- Never commit real financial records, private messages, OTPs, passwords, full card or account numbers, keys or tokens. Use made-up test data.
- Never log sensitive details.
