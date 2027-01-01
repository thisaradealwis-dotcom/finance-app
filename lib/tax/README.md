# Tax

Owns Sri Lankan year-of-assessment rules, tax calculations, tax reporting and tax-pack export.

The existing tax calculation, report and screen implementations have been relocated under `lib/tax/`. Their tests are grouped under `test/tax/`.

Tax calculations must use confirmed Records data and explicit tax-year rules. Relocation does not independently certify tax correctness or legal compliance.
