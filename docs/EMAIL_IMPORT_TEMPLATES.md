# Finance email template library

This document records the financial email formats observed in the project mailbox and the deterministic rules implemented in lib/email_templates.dart. It contains sender/template metadata only, not the user's transaction history or original email bodies.

## Automatically extracted completed transactions

| Sender | Template | Extracted fields | Accounting treatment |
|---|---|---|---|
| support@pickme.lk | PickMe trip receipt | Trip ID, paid amount, trip date, ride/delivery type, cash indicator | Expense; transport |
| noreply@ipayglobal.ai | iPay transaction summary | Amount, transaction date, transaction ID, type, payee, status | Fund transfers remain transfers; utility payments are expenses; bank destinations require confirmation |
| web.jms@keells.com | Keells e-bill | Bill date, store, bill number, net total, payment method | Expense; groceries |
| noreply@waterboard.lk | NWSDB payment confirmation | Amount paid, transaction ID, payment method, payment date | Expense; utilities |
| commercial_bk@combank.net | ComBank Digital transfer alert | Transfer description, amount, notification transaction date | Transfers remain transfers; own credit-card payments are liability repayments |
| noreply@erl2.gov.lk | Online revenue-licence receipt | Reference number, amount, transaction date | Expense; vehicle expenses |

The parser uses actual transaction/bill date labels. It does not substitute the Gmail received date when the transaction date is missing.

## Bill notices and payment status

| Sender | Template | Extracted fields | Rule |
|---|---|---|---|
| noreply@waterboard.lk | NWSDB e-bill | Amount due, bill reference/month, due date | Creates a bill reminder only; never an expense |
| ebill@edl.lk | Electricity e-bill | Current monthly charge, total due, reading date | Current charge and total due remain separate; no due date is inferred |
| ebill@ceb.lk | CEB electricity e-bill | Current monthly charge, total due, reading date | Current charge and total due remain separate; total due can be lower due to credit balance; no due date is inferred |
| noreply-pay@ceb.lk | CEB gateway acknowledgement | Amount paid to CEB, total amount, payment date, payment order/reference | Pending settlement; user must verify the final bank debit before recording an expense |
| combankqplus@combank.net | Q+ declined payment | Declined amount and failure status | Informational only; never a completed expense |
| commercial_bk@combank.net | ComBank bill-payment status | Biller and completed status; sample did not provide amount/date | Match to a bank debit; never invent missing fields |

## Statements and investment documents

| Sender | Document | Current app treatment |
|---|---|---|
| e-statement@combank.net | ComBank credit-card statement PDF | Statement notice; import PDF separately |
| e-statements@sampath.lk | Sampath credit-card statement PDF | Statement notice; import PDF separately |
| hnbcardstatement@hnb.lk | HNB credit-card statement PDF | Statement notice; import PDF separately |
| e-statements@hnb.lk | HNB account statement PDF | Statement notice; import PDF separately |
| estatement@info.nationstrust.com | Nations Trust / FriMi statement or WHT attachment | Statement notice; import PDF separately |
| cdsestatements@cse.lk | CDS portfolio statement PDF | Investment statement notice; import separately |
| cdswarrantdetails@cse.lk | Dividend entitlement notice | Per-share value and record date only; not income received |
| cdse-warrants@cds.lk | Dividend e-warrant and tax certificate | Attachment notice; net remittance not extracted from email body |
| documentation@nestorstockbrokers.lk | Trade confirmation PDF | Investment document; not ordinary spending or income |
| dbauto.email14@db.com | Dividend payment advice PDF | Attachment contains value date, gross dividend, tax, net remittance and bank reference; PDF parsing remains pending |
| no-reply-cmp@dialog.lk | Subscription order E-form PDF | Order acknowledgement only; amount payable/rental in attachment is not proof of payment |

Password-protected statement PDFs must be opened with a password supplied by the user at import time. The app must not derive statement passwords from dates of birth or account numbers, and must not save them by default.

## Local sender-rule learning

The app also retains the existing encrypted SenderChoices store. A user can approve a sender and define amount/date labels, merchant text and income direction. These rules are simple text-label patterns, not executable code. They can act as a fallback when a known sender changes its email template, but only after the user approves the sender and accepts the rule. A missing transaction date never falls back to the Gmail received date. This is user-guided local rule learning, not automatic cloud model training.

## Extraction and accounting safeguards

- Use exact sender addresses and separate templates for different message types from the same sender.
- Prefer labelled transaction amounts over balances, gross totals or arrears-inclusive totals.
- Use the Keells Total Net Amount, not item-line sums or Total Gross Amount.
- Use NWSDB Amount Paid for payment receipts and Amount Due for bill notices.
- Keep EDL Monthly Bill separate from Total Due; the latter can include previous arrears.
- Treat CEB gateway acknowledgement as pending until the bank debit is verified.
- Treat card repayments and loan/lease repayments as liability settlements, not duplicate expenses.
- Treat own-account transfers as transfers, not income or spending.
- Treat dividend entitlements as not-yet-received income.
- Treat declined payments and subscription order acknowledgements as non-transactions.
- Do not invent missing transaction dates, due dates, amounts or references.
- Use stable source/message IDs for de-duplication; do not depend on full account or card numbers.
- Require explicit confirmation for unverified senders, transfers, bank payments and pending settlement records.

## Known gaps

1. Keells item lines are present in the email, but the current email importer records the net transaction total only. Item-level extraction/persistence is not yet implemented.
2. Nestor trade-confirmation and Deutsche dividend-advice PDFs are recognised but not yet parsed by the email importer.
3. Deutsche and Ceylinco dividend advice PDFs can be imported through the local PDF import path. CDS dividend warrants require a user-entered PDF password and their detailed parser still needs layout verification.
4. EDL email body does not provide a reliable due date; the app does not invent one.
5. ComBank bill-payment status emails may omit amount and date; the app waits for a bank statement/debit match.
6. Email payment confirmations are not yet automatically reconciled to every corresponding bill reminder. The user can review and mark bills paid through the bill workflow.
7. Dividend PDF import records net cash as the income amount and AIT separately; tax reporting adds withheld tax back to calculate gross investment income. Dividends are not taxable by default because tax treatment can depend on final-withholding status and the user's circumstances.
8. No reliable salary-credit email format was found in the selected historical sample. Salary and other bank-credit income should be imported from bank statements or entered manually until a real bank credit-notification template is observed.

## Privacy boundary

The parser and classifier in the Android app use deterministic local code. The Apps Script importer has no AI integration or external HTTP request. However, Apps Script runs on Google's cloud infrastructure and the current JSON export and copied statement PDFs in Google Drive are not end-to-end encrypted. Keep the folder private. A direct Gmail-to-Android import is still required to remove the plaintext Drive intermediate file. The current Android manifest explicitly removes INTERNET permission; enabling Gmail OAuth would require reintroducing network access and adding a Google read-only OAuth flow. Do not change that privacy boundary without the Product Owner's explicit approval.
