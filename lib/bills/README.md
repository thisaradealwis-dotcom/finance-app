# Bills

Owns existing bill and receipt records, bill item lines, due records, recurring obligations and local reminders.

The existing bill-item and due models, bill service, reminder service and bill/due screens have been relocated under `lib/bills/`. Their tests are grouped under `test/bills/`.

This relocation does not claim that every planned bill-capture or OCR capability is complete. Bill evidence must link to the canonical Records entry rather than create duplicate spending.
