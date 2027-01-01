# Records module

Owns the canonical confirmed ledger: income, expenses, transfers, categories, Entry model, matching, duplicate detection and ledger-facing exports.

Existing code to relocate without behaviour changes: `entry.dart`, `matching.dart`, `export.dart`, and `screens/entry_form.dart`.

The canonical Entry model belongs here. Other modules must depend on this model through a stable public contract and must not duplicate it. Migration is pending; this folder currently establishes the ownership boundary only.
