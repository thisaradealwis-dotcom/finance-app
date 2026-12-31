# Email to app: set up (once per person, about 10 minutes)

The same steps are in the app, with buttons that copy both files: **More → Email receipts → Set up the script**.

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

## Banks
A bank's email becomes a record only after you give that sender a reading rule: **Email senders → Set rule**. Bank records are never added by **Add all safe receipts**.

## New senders
New senders are found only when the subject says receipt, invoice, bill, statement or payment. Mail from personal addresses (gmail, yahoo and similar) is never picked up. Approve or reject each one in the app. To stop the script copying a rejected sender, label one of their emails **NRF** in Gmail (create the label once; a browser may be needed).

## Optional AI suggestions
1. Get a key at `aistudio.google.com`.
2. In the script: **Project Settings → Script Properties → Add**: name `GEMINI_KEY`, value your key. Never paste the key anywhere else.
3. Add your name and street to `MASK_WORDS` in `Code.gs`.

One example email per new sender is sent, with all digits changed to 9, email addresses and greetings hidden. **Names elsewhere in the text can still go.** On the free tier Google may read and use it. Without a key everything else works; you fill the rule yourself in the app.

**To stop:** delete the project, or remove it at `myaccount.google.com/permissions`, and delete the Drive folder.

**Know this:** the files in Drive are not encrypted. Turn on 2-step verification. Give your wife a copy of the project without your key.
