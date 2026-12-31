# Email to app: set up (once per person, about 10 minutes)

1. On your phone open Chrome, go to `script.google.com`, turn on **Desktop site**, and press **New project**. Name it `My Finance Email`.
2. Gear icon (**Project Settings**): tick **Show "appsscript.json" manifest file in editor**.
3. In the editor open `appsscript.json`, delete everything, paste our `appsscript.json`.
4. Open `Code.gs`, delete everything, paste our `Code.gs`. Press **Save**.
5. Choose the function **setup** and press **Run**.
6. Google asks for permission. It warns the app is unverified because you wrote it for yourself: **Advanced → Go to My Finance Email → Allow**.
7. The log shows how many emails were found per sender. A `0` means that address is wrong or sent nothing in 35 days.
8. To read older mail, choose **importHistory** and press **Run** once. It continues by itself.
9. In the app: **More → Email bills & receipts → Import email file → Drive → Finance Email**. Pick `finance-email.json` (last 35 days) or a `finance-email-history` file.

It then runs every hour. Bank-statement PDFs are copied to **Finance Email → statements**; import them in **Statements**. Dividend warrant/payment-advice PDFs are not copied by the script; save or share those from Gmail to your phone and import them locally.

## Format compatibility

Use the `Code.gs` and `appsscript.json` files in this folder together. The app currently expects the `my-finance-email` **version 1** export (`finance-email.json`) and parses/approves each email on the phone. Do not replace this script with the separately supplied v3 `finance-records.json` / `recurring-bills.json` exporter: that is a different schema, defaults non-promotion records to expense, and can fall back to the email-received date when an extracted bill date is missing. It is not a drop-in replacement for this app.

## Recognised senders
The importer has separate sender groups for PickMe/iPay receipts, bank statements and additional financial senders observed in this project, including Keells, EDL, CEB, NWSDB, ComBank Digital/Q+, CDS, Ceylinco dividend warrants, Nestor Stockbrokers, Deutsche Bank dividend advice, Dialog and the revenue-licence portal. New senders are also found when the subject mentions receipt, invoice, bill, e-bill, statement, payment, renewal, premium, subscription, due, alert or policy. Mail from personal addresses (gmail, yahoo and similar) is never picked up. Approve or reject unknown senders in the app. To stop the script copying a rejected sender, label one of their emails **NRF** in Gmail (create the label once; a browser may be needed).

## Privacy and processing

- The importer contains no AI integration and makes no external HTTP/API requests.
- Email parsing and transaction classification happen in the Android app using local deterministic rules.
- Apps Script itself runs on Google's cloud infrastructure and reads the selected Gmail messages.
- The exported `finance-email.json` and copied statement PDFs in Drive are **not end-to-end encrypted**. They contain financial information. Keep the Finance Email folder private and do not share the files.
- This Drive export is a temporary transfer method, not a local-only architecture. A direct Gmail-to-Android import is still required to remove the plaintext Drive intermediate file.
- The script redacts labelled account/mobile identifiers, Luhn-valid or labelled card numbers, names, addresses, vehicle identifiers, cashier/Nexus identifiers and password-instruction lines before exporting message text. It preserves non-card transaction references for matching. Redaction reduces exposure but cannot guarantee that every personal detail in every email is removed.

**To stop:** delete the project, or remove it at `myaccount.google.com/permissions`, and delete the Drive folder.

**Know this:** the files in Drive are not end-to-end encrypted. Turn on 2-step verification, keep the folder private, and delete the export when it is no longer needed.
