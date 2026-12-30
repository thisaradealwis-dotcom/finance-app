# Google Apps Script email export for Finance App

This optional import source runs in your own Google account. Finance App does not sign in to Gmail or connect to your mailbox.

## What it does
- Requests Google's Gmail read-only permission. That OAuth scope is mailbox-wide read-only access, although this script queries only the configured senders and finance-related subject terms.
- Every hour, exports the last 35 days of selected finance-related emails to `Finance Email/finance-email.json`.
- Includes configured receipt and bank senders, plus limited new senders found by finance-related subject words.
- Can create one-time history exports from 1 April 2025. Run `importHistory` once; the script continues in batches.
- Saves statement PDF attachments in `Finance Email/statements` for separate import through Bank Statements.
- Never sends or deletes email. It does not add labels or change your mailbox.
- Does not use Gemini or any external AI service. Sender reading rules are created and approved locally in Finance App.

## Setup
1. Open [script.google.com](https://script.google.com) in Chrome. On a phone, enable **Desktop site**.
2. Create a project named **My Finance Email**.
3. In Project Settings, enable **Show appsscript.json manifest file in editor**.
4. Replace the manifest with this folder's `appsscript.json`.
5. Replace `Code.gs` with this folder's `Code.gs`, then save.
6. Select `setup` and press **Run**. Review Google's permissions before allowing Gmail read-only and Drive file access.
7. Check the execution log for sender counts.
8. To export older messages, select `importHistory` and run it once.
9. In Finance App, open **More → Email receipts**, acknowledge the Drive-export privacy notice, and choose **Import email file**. Select `finance-email.json` from **Finance Email**. History exports are named `finance-email-history-YYYY.json`.

## Sender controls
- New senders are found only when the subject contains receipt, invoice, bill, statement or payment terms.
- Personal email domains are excluded from new-sender discovery.
- In Finance App, review each sender. Approve or reject it, then create and test a reading rule locally before accepting it.
- To stop the script copying a rejected sender, label one of their messages **NRF** in Gmail. The app's rejection setting alone does not change Gmail.

## Data protection — read before using
The JSON export and statement PDFs are stored in your Google Drive. They are **not end-to-end encrypted by Finance App**. Google applies its own Drive security and encryption, but Google Drive and anyone you share the files with may be able to access their contents. Do not share the folder or files.

The script filters common credential and security-code patterns and masks long card numbers, but automated filtering cannot guarantee that every sensitive field is removed. Review the scope and contents before using real mailbox data. The app re-checks imported email text locally and discards messages that match its sensitive-content rules.

The script uses an hourly trigger only after you explicitly run `setup`. To stop collection, delete the trigger in Apps Script or delete the project, revoke its Google account access, and remove the Drive folder and exports.

**Test with synthetic email data first. Do not use real financial data until the project's security gates are approved.**
