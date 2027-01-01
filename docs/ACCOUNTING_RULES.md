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

## Integration boundary

The accounting rules and statement reconciliation core are deterministic and
unit-tested with synthetic data. They do not yet replace the existing `Entry`,
`Link`, statement import UI or `Store` persistence path. Durable database
persistence, migration, user-facing account/classification forms and end-to-end
statement import wiring remain required before these rules are active in the
installed application. This PR must not be represented as a completed user-facing
accounting feature.
