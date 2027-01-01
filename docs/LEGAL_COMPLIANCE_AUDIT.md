# Legal, privacy and accessibility review

**Review date:** 1 January 2027  
**Target jurisdiction:** Sri Lanka  
**Status:** Initial engineering review — not a legal opinion and not approval for public release.

## Current product facts checked

- The app is described in `pubspec.yaml` as a private personal-finance app.
- Current direct Flutter dependencies are Flutter, image_picker, path, path_provider, sqflite_sqlcipher and tesseract_ocr. No analytics, advertising, social widget, WebView, remote AI or cloud SDK is declared as a direct dependency.
- The build workflow checks that the generated APK does not request Android `INTERNET` permission and disables Android automatic backup.
- The database is encrypted using SQLCipher and an Android Keystore-protected key.
- Bill images, some settings, pending SMS staging and exported backup files are not encrypted in the current implementation. The legal notice must not imply that all app data is encrypted.
- Users can manually select files for import and choose a destination for exports. A third-party file provider selected by the user may process the file under its own terms.
- SMS processing is optional. An in-app explanation and affirmative acknowledgement are now required before processing; the SMS screen also provides a withdrawal control that turns off weekly scanning and clears staged SMS copies.
- The app contains local calculations and observations, not a connected AI adviser. It is not a bank, payment provider, lender or professional tax service.

## Changes made in this review

1. Added in-app draft Privacy Policy and Terms and Conditions screens, accessible from More.
2. Marked both documents as drafts and left publisher identity/contact fields as explicit placeholders. They must not be treated as final legal documents.
3. Added an SMS processing acknowledgement with a local consent record and a withdrawal action.
4. Removed obsolete claims about a Google Apps Script / Gmail integration and corrected the email-import descriptions to local file import or manual paste.
5. Renamed the misleading screen title “Financial advisor” to “Financial insights”.
6. Added keyboard action hints to the main transaction, bill, debt, goals and tax data-entry forms.
7. Added theme-aware contrast colours for key muted, income and spending text; exact contrast and accessibility still require device-level verification.
8. Added widget tests for the legal screens.
9. Updated the emulator smoke test to reflect removal of the script setup flow and the new SMS consent step.

## Sri Lankan legal framework to validate before release

### Personal Data Protection Act

The Personal Data Protection Act, No. 9 of 2022, as amended by Act No. 22 of 2025, has provisions under sections 2 and 3 and Parts I and III appointed to commence on 1 January 2027 by Gazette Extraordinary No. 2498/16. This includes core rules for processing personal data and controller/processor responsibilities. The developer must assess whether and how the Act applies to the developer's own processing and the app's distribution model. A local-only architecture reduces some transfer and processor risks; it does not by itself prove compliance or establish an exemption.

Official sources:
- Data Protection Authority: https://www.dpa.gov.lk/Background
- Gazette Extraordinary No. 2498/16: https://documents.gov.lk/api/content-file-proxy?file=%2Fextra-gazette-content%2F2498-16_E_1785745588.pdf
- PDPA and Amendment Act: https://www.dpa.gov.lk/dataprotectionact

### Consumer protection and e-commerce

The Consumer Affairs Authority Act, No. 9 of 2003 applies to consumer goods and services. CAA Direction No. 91 (Gazette No. 2332/15, 17 May 2023) sets requirements for e-commerce entities and platform operators, including transparent terms, pricing, privacy practices and transaction information. Its application to this app depends on whether the developer offers or sells the app, subscriptions or other services online. Do not add checkout, subscriptions or paid services without a separate transaction-law review.

Official sources:
- CAA Act: https://www.caa.gov.lk/web/index.php?id=111&lang=en&option=com_content&view=article
- CAA Direction No. 91: https://caa.gov.lk/web/images/Direction/English/sec10/91_E.pdf

### Copyright and licences

Sri Lanka's Intellectual Property Act, No. 36 of 2003 protects original works including photographs, illustrations, software and text. No third-party promotional photography or testimonial image has been identified in the app assets reviewed; the bundled assets visible in the project are OCR data. Recheck every future image, icon pack, font, illustration, sound and copied text against its licence and retain proof of permission. Also retain the third-party package licence notices for Flutter dependencies.

Official sources:
- WIPO Lex — Intellectual Property Act: https://www.wipo.int/wipolex/en/legislation/details/6705
- Google Play SMS permission policy: https://support.google.com/googleplay/android-developer/answer/10208820
- National Intellectual Property Office: https://nipo.gov.lk/web/index.php?Itemid=149&catid=10&id=31%3Acopyrights&lang=en&option=com_content&view=article

### Electronic transactions

The Electronic Transactions Act, No. 19 of 2006, as amended by Act No. 25 of 2017, may be relevant if the app uses electronic notices, records or contracts. Do not assume a checkbox alone creates a fully enforceable contract; preserve the version of terms, timestamp, user action and a durable record if acceptance is used for a commercial service.

Official sources:
- ICTA legal framework: https://www.icta.lk/legal-framework
- Electronic Transactions (Amendment) Act: https://documents.gov.lk/view/acts/2017/11/25-2017_E.pdf

## Outstanding release blockers and risks

| Risk | Current finding | Required action |
|---|---|---|
| Publisher identity | Legal name, address and contact are unknown | Supply and verify the responsible person/entity and support/privacy contact; replace placeholders. |
| Privacy roles and lawful basis | Not formally assessed | Sri Lankan counsel to assess controller/processor roles, purpose, lawful basis, notices, rights handling, retention, breach response and any DPO/DPIA requirements. |
| Unencrypted files | Bill photos, settings, pending SMS staging and exports are not encrypted | Encrypt these at rest and in backups, or explicitly assess and accept the risk before release. Prefer encryption. |
| SMS permission policy | SMS access is a restricted permission. Google Play lists SMS-based money management (including budget tracking) as a possible eligible use, subject to review and approval; eligibility is not automatic. | Submit the accurate Permissions Declaration Form, explain that SMS import is core to personal finance tracking, retain the prominent disclosure/consent flow, minimise stored SMS data, and wait for Play approval before publishing with READ_SMS. |
| Email import provenance | Local import format includes sender-verification flags and legacy sender rules | Document the format and provenance; never imply Google verified a sender unless that verification actually occurred. |
| Financial/tax calculations | Calculations may be mistaken or become outdated | Validate against current Sri Lankan tax law, label estimates, record tax-year/rule versions and test boundary cases. |
| Consumer-facing sales | No pricing, subscription or checkout currently identified | If monetised or sold online, review cancellation, refunds, pricing, renewal, complaint and consumer disclosures. |
| Third-party file destinations | User may export to another app/provider | Warn before export; ensure the export format and destination choice are clear. |
| Consent records | SMS consent is stored locally in a settings file | Protect consent records from tampering where practicable; record policy version and withdrawal; ensure withdrawal disables all relevant processing. |
| Accessibility | Theme-aware colour changes and keyboard actions made; full WCAG/mobile audit not complete | Verify contrast for all text and states, screen-reader labels, focus order, scalable text, touch target size and error announcements on real devices. |
| Images and alt text | No app-bundled promotional images found in reviewed asset tree | If images are added, verify licence and provide meaningful semantics/alternative text; user receipt photos should have accessible descriptions where shown. |
| Reviews and claims | No testimonial/review section identified in the reviewed screens; “Financial advisor” label removed | Keep reviews genuine, evidenced and consented; do not add ratings, endorsements, savings claims or security promises without evidence. |
| Store disclosures | App-store data safety and permission declarations not prepared | Complete accurate Play Store privacy/data safety disclosures and permission declarations before submission. |

## Release decision

**Not approved for public release yet.** The legal screens are draft templates, not legal sign-off. Publisher details, the final data-flow and storage audit, encryption remediation, platform-policy review, current tax-rule verification, full accessibility testing and review by a Sri Lankan lawyer remain necessary. Do not market the app as legally compliant or fully secure until those items are completed and evidenced.
