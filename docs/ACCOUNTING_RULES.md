# Accounting rules and statement reconciliation

This document describes the deterministic accounting domain introduced in
`lib/records/accounting/accounting.dart`.

## Account types

- Bank, wallet and cash accounts are asset accounts with positive balances.
- Credit-card accounts are liabilities; a positive balance is money owed.
- Loan receivable accounts track money lent to other people.
- Loan payable accounts track money borrowed from other people.

Each bank account, wallet and credit card has its own ID. A card payment must
identify both the exact funding account and the exact card.

## Transaction treatment

| Event | Account movement | Spending / income |
|---|---|---|
| Cash, bank or wallet expense | Funding asset decreases | Spending increases |
| Credit-card purchase | Selected card debt increases | Spending increases |
| Card payment | Bank/wallet decreases; selected card debt decreases | No spending |
| Card interest or fee | Card debt increases | Spending increases |
| Bank or wallet fee | Funding asset decreases | Spending increases |
| Internal transfer | Source asset decreases; destination asset increases | No spending |
| Loan given | Asset decreases; loan receivable increases | Neither |
| Loan received | Asset increases; loan payable increases | Neither |
| Loan repayment received | Asset increases; receivable decreases | Neither |
| Loan repayment made | Asset decreases; payable decreases | Neither |
| Gift received / given | Asset increases / decreases | Gift received is income; gift given is spending |
| Shared meal or trip contribution received | Asset increases | Reduces the linked shared expense |
| Unclassified receipt / payment | Asset increases / decreases | Neither until classified |
| Refund to bank / credit card | Asset increases / card debt decreases | Reduces spending |

A transfer fee is a separate bank-fee transaction, so the transfer itself remains
non-spending while the fee is counted as spending.

## Statement reconciliation

Statement observations have stable IDs. Re-importing an existing ID is ignored.
A bank debit and a credit-card credit are automatically paired only when:

- The bank line is a debit and the card line is a credit described as a payment.
- Both have the same non-empty bank reference.
- Amounts match and dates are within three days.
- Any supplied related-account IDs agree.

Amount/date-only matches are deliberately not automatic. Ambiguous lines remain
unpaired for review. A confirmed pair emits one `cardPayment` ledger event:
bank asset decreases, selected card liability decreases, and spending is unchanged.

## Application integration

The integration branch now connects the rules to the app:

- SQLCipher database schema version 12 stores bank/wallet/cash/loan accounts,
  accounting events, statement observations and card-payment pairs.
- Store posts the event, account balance changes, reporting deltas and posting
  audit data in one SQLite transaction. Duplicate event IDs are no-ops.
- Existing credit-card records in `financial_accounts` are reused as separate
  card liability accounts; no duplicate card registry is created.
- Each account has an opening-balance date. Older imported transactions remain in
  spending/income history but do not change a balance already established at a
  later opening date; posting audit data records whether a balance was affected.
- The Accounts & money movements screen supports account creation, account
  selection, transaction classification and payment-channel capture.
- Statement import asks the user to select the exact bank/wallet or card account.
  Statement observations are persisted with stable account-scoped IDs.
- Card repayments are paired across statement import order only when the
  non-empty reference, amount, date tolerance and one-to-one match agree.
  Ambiguous/no-reference lines remain unpaired; they are not auto-matched by
  amount/date alone.
- Accounting accounts, events and reconciliation evidence are included in the
  existing encrypted database backup extras and restore path.

## Remaining integration boundary

The new accounting ledger is an additional accounting path; it does not silently
rewrite historical `Entry` records. The legacy Activity list, legacy manual
Entry form, Home/Reports/Advisor totals and SMS/email candidate flows still use
the original `Entry` ledger. Those screens are not yet unified with the new
accounting event totals. Statement import writes the existing statement review
links and the new account-scoped reconciliation evidence; user decisions for
unmatched lines still use the existing review flow.

Therefore this PR integrates the accounting rules with local persistence,
accounting entry UI and statement import, but it is **not yet a complete
replacement of every legacy transaction workflow or dashboard**. Product Owner
acceptance and independent review remain required before merge.
