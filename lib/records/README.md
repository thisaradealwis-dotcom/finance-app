# Records

Owns the canonical confirmed ledger: income, expenses, transfers, categories, the single `Entry` model, matching, duplicate detection and ledger-facing exports.

The existing Entry model, matching and export code, and transaction-entry screen have been relocated under `lib/records/`. Their tests are grouped under `test/records/`. Legacy import paths remain as compatibility exports where required.

Other modules must use this canonical Entry model and must not create competing transaction models.
