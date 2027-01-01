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
| `lib/core/*` (shared infrastructure, backup and composition screens) | Core |
| `lib/records/{models,matching,export,screens}/*` | Records |
| `lib/inbox/{sms,email_import,statements,screens}/*` | Inbox |
| `lib/bills/{models,services,reminders,screens}/*` | Bills |
| `lib/debt/{debt_payoff,screens}/*` | Debt |
| `lib/tax/{calculations,reports,screens}/*` | Tax |
| `lib/advisor/{goals,insights,home_cards,screens}/*` | Advisor |
| `lib/family/workspaces/*` (existing prototypes only) | Family |
| `lib/screens/{app_shell,home,customise,feature_screens,complete_modules}_screen.dart` and app composition | Core/navigation; confirm exact ownership during move |
| `lib/backup.dart`, `lib/files.dart`, backup screens | Core/security and backup boundary; retain encrypted-only policy |

## Migration status (1 January 2027)\n\nExisting implementation files have been physically copied into their owning module directories on PR #63. Old source paths are retained as temporary export shims where compatibility is needed. Tests remain under `test/` and their imports are being pointed at the new module paths. This is a source relocation, not completion of missing product capabilities: Family currently contains workspace prototypes, not a finished device-pairing/transfer implementation.\n\n`core/store.dart` and backup persistence still touch feature-owned models and matching logic. This is known transitional coupling; extracting feature repositories from the shared encrypted database is a separate, behavior-sensitive refactor and must be validated before claiming the Core dependency rule is fully satisfied.\n\n## Dependency rules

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
