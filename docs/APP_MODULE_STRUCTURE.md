# Application module structure

This document defines ownership boundaries for the existing application. This is a structural relocation: preserve behaviour and data contracts. Do not add product features as part of this work.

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
  family/     Device pairing, transfer and permissions (existing workspace prototypes only)
  main.dart   Application composition root

test/
  core/ records/ inbox/ bills/ debt/ tax/ advisor/ family/
  integration/   Cross-module data-integrity and workflow tests
```

## Source and test relocation status

On PR #64, the existing implemented source files and screens were moved into their owning `lib/<module>/` directories. Existing module tests are grouped under matching `test/<module>/` directories. The cross-module data-integrity test is under `test/integration/`. The root `test/widget_test.dart` is a small composition-root smoke test and prevents Flutter's project-generation step from inserting its unrelated default template. Old source import paths remain as temporary compatibility exports; they are not duplicate implementations.

This is a source/test relocation, not a claim that all planned product capabilities are delivered. Family currently contains workspace prototypes, not a finished Bluetooth pairing or device-to-device transfer implementation. The Bills folder contains the existing bill/due/reminder implementation; this relocation does not certify that every planned OCR/capture capability is complete.

## Known architecture exception

`lib/core/store.dart` still owns shared encrypted database access while also containing feature-specific schema and persistence code and importing Records, Bills and Inbox types. `lib/core/entry.dart` is also a temporary export into the Records-owned Entry model. Consequently, the intended dependency rule that Core must not depend on feature modules is not yet fully met. Extracting feature repositories and stable contracts is a separate, database-sensitive refactor and must be reviewed and tested independently.

## Dependency rules

1. Feature modules may depend on Core abstractions.
2. Core should not import Records, Inbox, Bills, Debt, Tax, Advisor or Family; the current Store/Entry exceptions are explicitly documented above.
3. Cross-module communication should use explicit interfaces/contracts and avoid circular imports.
4. The canonical ledger Entry model has one owner: Records.
5. Keep each module's existing models, services/repositories, screens and tests together.
6. Move existing source without rewriting business logic. Update imports mechanically and preserve public APIs where practical.
7. Retain compatibility exports until an import audit confirms they can be removed safely.
8. Preserve Android-native code, assets, build configuration and CI paths unless a separately reviewed change requires otherwise.

## Mandatory product constraints

- Local-only financial processing: no backend, cloud database, cloud sync, automatic network calls or external AI processing of financial data.
- Manual local file import is permitted. Family exchange must be direct device-to-device and encrypted.
- No new product features or business-rule changes during structural relocation.
- Database/background scanning changes require separate review.
- No PR is merged without Product Owner approval.

## Migration status

| Module | Existing implementation relocation | Test relocation | Remaining boundary / capability notes |
|---|---|---|---|
| Core | Done in this migration | Done | Store still contains feature-specific persistence; dependency extraction pending |
| Records | Done | Done | Canonical Entry ownership is Records; Store coupling remains |
| Inbox | Done | Done | Manual/local email only; no mailbox integration |
| Bills | Existing bill/due/reminder code moved | Done | Does not claim all planned OCR/capture capabilities |
| Debt | Existing debt/account code moved | Done | No claim of new debt capabilities |
| Tax | Existing tax code moved | Done | Tax correctness/legal review remains separate |
| Advisor | Existing goals/insights/home-card/offers code moved | Done | No external AI; planned capabilities may remain incomplete |
| Family | Existing workspace prototypes moved | Done | Bluetooth pairing/transfer is not delivered |
| Navigation/composition | Main remains composition root; screens grouped under Core | Core + root smoke test | Final dependency audit remains |

A module is considered relocated only when its existing implementation, screens, tests and imports are represented in the target layout. Relocation does not equal product-feature completion.
