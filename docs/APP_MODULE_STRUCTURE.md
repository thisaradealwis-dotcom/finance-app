# Application module structure

This document defines ownership boundaries for the existing application. The folders show where code belongs. They do not mean every feature is built.

## Target layout

```text
lib/
  core/       Shared infrastructure: database, encryption, app lock, files, design, navigation, settings
  records/    Canonical ledger entries, income, expenses, transfers, categories, matching, duplicate checks
  inbox/      SMS, manually imported email, statements, parsers, evidence staging and review queues
  bills/      Bill/receipt records, item lines, recurring obligations and reminders
  debt/       Financial account debt models, credit cards, loans, leases and repayment planning
  tax/        Sri Lankan tax calculations, reports and tax-pack export
  advisor/    Budgets, goals, deterministic insights and offers
  family/     Device pairing, transfer and permissions (not built yet)
  main.dart   Application composition root

test/
  core/ records/ inbox/ bills/ debt/ tax/ advisor/ family/
  integration/   Cross-module data-integrity and workflow tests
```

## Known gap

`lib/core/store.dart` still holds feature-specific tables and code and imports Records, Bills and Inbox types. Splitting it is a separate, database-sensitive task.

## Dependency rules

1. Feature modules may depend on Core abstractions.
2. Core should not import Records, Inbox, Bills, Debt, Tax, Advisor or Family; the Store exception is documented above.
3. Cross-module communication should use explicit interfaces/contracts and avoid circular imports.
4. The canonical ledger Entry model has one owner: Records.
5. Keep each module's existing models, services/repositories, screens and tests together.
6. Preserve Android-native code, assets, build configuration and CI paths unless a separately reviewed change requires otherwise.

