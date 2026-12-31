# Email export compatibility and safety review

## Supported export formats

The app accepts two formats:

- **v1**: `app: my-finance-email`, `version: 1`, with an array of email `messages`. The app applies local sender rules and the supported PickMe/iPay parsers.
- **v3**: `app: my-finance-email`, `version: 3`, with structured `records`. The app imports only `bill` and `transaction` records denominated in LKR. Promotions and bank statements remain separate.

Every normal bill/transaction imported from either format must be reviewed individually. The user can edit the amount and date and select **Income** or **Expense**. The app requires explicit confirmation that the date is the actual bill/transaction date, not merely the email received date. Unsupported currency, malformed dates, missing amounts, invalid senders and incomplete records are counted as unread rather than silently posted.

Card repayments, loan/lease repayments and transfers retain their separate accounting path to avoid counting a liability settlement or own-account transfer as ordinary spending.

## Important date behaviour

An email's `internalDate` is the time Gmail received the email. It is not proof of the bill date, purchase date or payment date. The v3 script can fall back to that timestamp when its model does not return `billDate`. The app therefore treats imported dates as suggestions and requires the user to confirm or change them before saving.

For v1 sender rules, a rule without a date label no longer silently substitutes the email received date. That message goes to manual review instead.

## Review of the supplied v3 Apps Script

The v3 script can produce a compatible structured export, but it must not be treated as a trusted accounting source.

1. Its optional Gemini path sends email text to an external Google model. Masking only 12–19 digit sequences is insufficient: names, addresses, phone numbers, shorter account references and other personal details may remain. Do not configure `GEMINI_KEY` for this local-first app. If Gemini is disabled, remove the `script.external_request` OAuth scope from the Apps Script manifest as well.
2. The script's fallback date is the Gmail received timestamp. Model-returned dates are not strictly validated against the source email before being written.
3. `amountAppearsInText_` can produce false positives because it searches for numeric substrings; a short amount can match part of a larger number.
4. The Drive JSON exports and saved PDF attachments are not end-to-end encrypted by the app. Protect the Google account and Drive folder; do not share these exports as though they were encrypted app backups.
5. The Apps Script output is an import source, not a direct live connection. The user must select and import the file in the app.

## Recommended operating mode

- Prefer the v1 export with the Apps Script Gemini key unset and use local sender rules in the app.
- If importing a v3 file, inspect every row and confirm the actual date, amount and direction before saving.
- Import statement PDFs separately through the app's statement workflow.
- Never put real financial exports, passwords, API keys or recovery passphrases into test fixtures or GitHub Actions logs.
