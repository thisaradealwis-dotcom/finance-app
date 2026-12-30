# Email to app: set up (once per person, about 10 minutes)

1. On your phone open Chrome, go to `script.google.com`, turn on **Desktop site**, and press **New project**. Name it `My Finance Email`.
2. Gear icon (**Project Settings**): tick **Show "appsscript.json" manifest file in editor**.
3. In the editor open `appsscript.json`, delete everything, paste our `appsscript.json`.
4. Open `Code.gs`, delete everything, paste our `Code.gs`. Press **Save**.
5. Choose the function **setup** and press **Run**.
6. Google asks for permission. It warns the app is unverified because you wrote it for yourself: **Advanced → Go to My Finance Email → Allow**.
7. The log shows how many emails were found per sender. A `0` means that address is wrong or sent nothing in 35 days.
8. In the app: **More → Email receipts → Import email file → Drive → Finance Email → finance-email.json**.

It then runs every evening by itself. Statement PDFs are in **Finance Email → statements**; import them in **Bank statements**.

**To stop:** delete the project, or remove it at `myaccount.google.com/permissions`, and delete the Drive folder.

**Know this:** the file in Drive is not encrypted. Turn on 2-step verification.
