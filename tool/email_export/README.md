# Email to app: set up (once per person, about 10 minutes)

1. On your phone open Chrome, go to `script.google.com`, turn on **Desktop site**, and press **New project**. Name it `My Finance Email`.
2. Gear icon (**Project Settings**): tick **Show "appsscript.json" manifest file in editor**.
3. In the editor open `appsscript.json`, delete everything, paste our `appsscript.json`.
4. Open `Code.gs`, delete everything, paste our `Code.gs`. Press **Save**.
5. Choose the function **setup** and press **Run**.
6. Google asks for permission. It warns the app is unverified because you wrote it for yourself: **Advanced → Go to My Finance Email → Allow**.
7. The log shows how many emails were found per sender. A `0` means that address is wrong or sent nothing in 35 days.
8. To read older mail, choose **importHistory** and press **Run** once. It continues by itself.
9. In the app: **More → Email receipts → Import email file → Drive → Finance Email**. Pick `finance-email.json` (last 35 days) or a `finance-email-history` file.

It then runs every hour. Statement PDFs are in **Finance Email → statements**; import them in **Bank statements**.

## Format compatibility

Use the `Code.gs` and `appsscript.json` files in this folder together. The app currently expects the `my-finance-email` **version 1** export (`finance-email.json`) and parses/approves each email on the phone. Do not replace this script with the separately supplied v3 `finance-records.json` / `recurring-bills.json` exporter: that is a different schema, defaults non-promotion records to expense, and can fall back to the email-received date when an extracted bill date is missing. It is not a drop-in replacement for this app.

## New senders
New senders are found when the subject mentions receipt, invoice, bill, e-bill, statement, payment, renewal, premium, subscription, due, alert or policy. Mail from personal addresses (gmail, yahoo and similar) is never picked up. Approve or reject each one in the app. To stop the script copying a rejected sender, label one of their emails **NRF** in Gmail (create the label once; a browser may be needed).

## Optional cloud AI suggestions — disabled by default

The importer works without cloud AI. This is the recommended setting for private financial email.

If you deliberately accept sending masked email text to Google:
1. Add `GEMINI_KEY` in Script Properties.
2. Add `ENABLE_CLOUD_AI` with the exact value `true`.
3. Understand that the script changes digits and masks email addresses/greetings, but **does not guarantee that names, phone numbers, addresses or other personal details are removed**.

Do not enable this for sensitive financial mail unless you have reviewed Google's current data-use terms for your account and accept the disclosure. The app ignores script-side AI suggestions and keeps sender approval and transaction confirmation on the phone. The current model ID is `gemini-3.5-flash-lite`; availability and quotas depend on your Google API account.
**To stop:** delete the project, or remove it at `myaccount.google.com/permissions`, and delete the Drive folder.

**Know this:** the files in Drive are not encrypted. Turn on 2-step verification. Give your wife a copy of the project without your key.
