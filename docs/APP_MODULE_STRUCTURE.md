# Application module structure

This document defines the target ownership boundaries for the existing application. This is a structural refactor only: existing behaviour and data contracts must be preserved. Do not implement new features as part of module relocation.

## Target layout

```text
lib/
  core/       Shared infrastructure: database, encryption, app lock, files, design, navigation, settings
  records/    Canonical ledger entries, income, expenses, transfers, categories, matching, duplicate checks
  inbox/      SMS, manually imported email, statements, parsers, evidence staging and review queues
  bills/      Bill/receipt capture, OCR, item lines, recurring obligations and reminders
  debt/       Financial account debt models, credit cards, loans, leases and repayment planning
  tax/        Sri Lankan tax calculations, tax reports and tax-pack export
  advisor/    Budgets, goals, deterministic insights and offers
  family/     Device pairing, encrypted device-to-device transfer and permissions
  main.dart   Application composition root
```

## Existing-code allocation

| Current source / screen | Target owner |
|---|---|
| `lib/core/*` (from PR #63) | Core |
| `lib/entry.dart`, `lib/matching.dart`, `lib/export.dart`, `lib/screens/entry_form.dart` | Records |
| `lib/sms.dart`, `lib/sms_queue.dart`, `lib/email.dart`, `lib/email_file.dart`, `lib/email_rules.dart`, `lib/statements.dart`, `lib/screens/{sms,email,senders,statement}_screen.dart` | Inbox |
| `lib/bill_item.dart`, `lib/bills.dart`, `lib/due.dart`, `lib/reminders.dart`, `lib/screens/{bills,dues}_screen.dart` | Bills |
| `lib/features/debt_payoff/*`, `lib/screens/financial_accounts_screen.dart` | Debt |
| `lib/features/tax_reporting/*` | Tax |
| `lib/goals.dart`, `lib/insights.dart`, `lib/home_cards.dart`, `lib/screens/{goals,offers}_screen.dart` | Advisor |
| `lib/workspaces/*` | Family |
| `lib/screens/{app_shell,home,customise,feature_screens,complete_modules}_screen.dart` and app composition | Core/navigation; confirm exact ownership during move |
| `lib/backup.dart`, `lib/files.dart`, backup screens | Core/security and backup boundary; retain encrypted-only policy |

## Dependency rules

1. Feature modules may depend on Core abstractions.
2. Core must never import Records, Inbox, Bills, Debt, Tax, Advisor or Family.
3. Cross-module communication must use explicit interfaces/contracts; avoid circular imports.
4. The canonical ledger Entry model must have one owner (Records). Other modules reference it; they must not create competing transaction models.
5. Keep each module's models, services/repositories, screens and tests together.
6. Move existing source files without rewriting business logic. Update imports mechanically and preserve public APIs where practical.
7. Do not delete source code during relocation. Confirm each old path is represented at its new path and all references are updated.
8. Preserve Android-native code, assets, build configuration and CI paths unless a separately reviewed change requires otherwise.

## Mandatory project constraints

- Local-only: no backend, cloud database, cloud sync, automatic network calls or external AI processing of financial data.
- Manual local file import is permitted. Family exchange must be direct device-to-device and encrypted.
- No new features or business-rule changes during this structural phase.
- One small pull request at a time, based on latest main; green analysis/tests/build and Product Owner review required.
- Database/background scanning changes require a second review. No PR is merged without Product Owner approval.

## Migration order

1. Core (PR #63; currently under review).
2. Records.
3. Inbox.
4. Bills.
5. Debt.
6. Tax.
7. Advisor.
8. Family.
9. Final navigation/composition and dependency audit.

A module is not considered migrated merely because its directory exists. It is complete only when its existing implementation, screens, tests and imports are moved and verified.
