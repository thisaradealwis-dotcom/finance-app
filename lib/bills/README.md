# Bills module

Owns bill and receipt capture, OCR, verified item lines, bill-to-ledger matching, recurring obligations, due records and local reminders.

Existing code to relocate without behaviour changes: bill item/bill/due/reminder services and bill/due screens. Keep the canonical financial event in Records; bill evidence must link to it rather than create duplicate spending. Migration is pending.
