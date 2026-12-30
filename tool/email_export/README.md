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

## New senders
New senders are found only when the subject says receipt, invoice, bill, statement or payment. Mail from personal addresses (gmail, yahoo and similar) is never picked up. Approve or reject each one in the app. To stop the script copying a rejected sender, label one of their emails **NRF** in Gmail (create the label once; a browser may be needed).

## Email content is processed by the script and reviewed locally in Finance App. No cloud AI service is used.

