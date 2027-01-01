import 'package:flutter/material.dart';

/// In-app legal information. The publisher identity and contact details must be
/// completed before public release; do not replace these fields with guesses.
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Privacy policy')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: const [
            _DraftNotice(),
            _LegalSection(
              title: 'Who is responsible for this app?',
              body: 'App: Finance App. Developer / data controller: [LEGAL NAME OR REGISTERED BUSINESS NAME]. Contact: [PRIVACY OR SUPPORT EMAIL]. Address: [BUSINESS ADDRESS]. These details must be completed and verified before the app is distributed publicly.',
            ),
            _LegalSection(
              title: 'What information the app handles',
              body: 'Depending on the features you choose to use, information may include income and expense entries, dates, categories, notes, bills and receipt images, debt and account details you enter, tax-related figures, imported statement contents, and selected email receipt files. If you enable SMS features, the app can read messages on the device to identify possible payment, bill and promotional information. Message content may be staged locally for review. Security and one-time-password messages are intended to be excluded by the app’s classification rules, but automated classification can make mistakes.',
            ),
            _LegalSection(
              title: 'How information is used',
              body: 'The app uses information on your device to maintain your records, identify possible duplicates, parse user-selected files, calculate summaries and reports, organise bills and debts, and show local observations. Imported information is not guaranteed to be complete or correct. You must review it before relying on it.',
            ),
            _LegalSection(
              title: 'Where information is stored and sent',
              body: 'This build is designed for local processing and has no app backend, cloud database, automatic cloud synchronisation, advertising SDK or external AI connection. The encrypted database is protected using a key managed through Android Keystore. This does not mean every file is encrypted: bill photos, some settings and temporary SMS staging data may be stored separately, and exported backup files are not encrypted in the current implementation. Treat those files as sensitive.',
            ),
            _LegalSection(
              title: 'Imports, exports and sharing',
              body: 'You choose files to import from your device. When you export or save a backup, you choose the destination using Android’s file interface; another app or storage provider you select may process the exported file under its own terms. Do not place an unencrypted backup in a shared or public location. Any device-to-device transfer feature must be reviewed separately before it is enabled for release.',
            ),
            _LegalSection(
              title: 'Permissions',
              body: 'SMS access is optional and is used only for the SMS-related features you activate. Photo or camera access may be requested when you choose to attach a bill image. You can decline optional permissions, although the related feature may not work. Android controls the permission prompts and settings.',
            ),
            _LegalSection(
              title: 'Third parties and embedded content',
              body: 'The current app build is not intended to embed third-party websites, advertising, analytics, social-media widgets or remote AI services. This statement must be rechecked whenever dependencies, SDKs, external links or integrations are added. A file destination you choose, such as a separate cloud-storage app, is outside the app developer’s direct control.',
            ),
            _LegalSection(
              title: 'Retention and deletion',
              body: 'Your records remain on your device until you remove them using the app’s controls, clear the app’s data or uninstall the app. In-app deletion may mark a record as deleted rather than securely erasing its underlying database data. A backup or exported copy may remain wherever you saved it; deleting information in the app does not delete those copies. Keep backups secure and delete copies you no longer need.',
            ),
            _LegalSection(
              title: 'Your choices and requests',
              body: 'You control the information you enter and the optional permissions you grant. For privacy questions or requests, contact [PRIVACY EMAIL]. The developer must establish and document a process for handling applicable data-subject requests and complaints before public distribution.',
            ),
            _LegalSection(
              title: 'Children',
              body: 'This app is designed for personal financial record-keeping and is not designed to collect children’s information. A parent or guardian should supervise any use by a minor. The developer must confirm an appropriate age policy before public distribution.',
            ),
            _LegalSection(
              title: 'Changes',
              body: 'This notice may be updated when the app’s features, data handling or applicable law changes. The version and effective date should be recorded for every published revision.',
            ),
            _LegalSection(
              title: 'Applicable law',
              body: 'The developer is based in Sri Lanka. This notice is prepared with Sri Lankan data-protection requirements in mind, including the Personal Data Protection Act, No. 9 of 2022, as amended. It is not a legal opinion and must be checked by a Sri Lankan lawyer against the final app and its actual distribution model.',
            ),
            Text('Draft version: 1 January 2027', style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
}

class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Terms and conditions')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: const [
            _DraftNotice(),
            _LegalSection(
              title: 'Agreement and publisher',
              body: 'These draft terms apply to Finance App. The publisher is [LEGAL NAME OR REGISTERED BUSINESS NAME], with contact details at [BUSINESS ADDRESS] and [SUPPORT EMAIL]. Complete these details and obtain legal review before public distribution.',
            ),
            _LegalSection(
              title: 'What the app does',
              body: 'Finance App is a personal record-keeping tool. It can store entries you create, import selected files, organise bills and debts, and calculate summaries from information available in the app. It is not a bank, payment service provider, lender, investment adviser, tax agent, accounting firm or regulated financial institution.',
            ),
            _LegalSection(
              title: 'No financial, tax or professional advice',
              body: 'Calculations, tax estimates, observations, reminders and repayment illustrations are informational tools only. They may be incomplete, based on incorrect or missing inputs, or unsuitable for your circumstances. They are not financial, investment, legal, accounting or tax advice. Verify figures against original records and obtain qualified advice before making important decisions or filing returns.',
            ),
            _LegalSection(
              title: 'Your responsibilities',
              body: 'You are responsible for the accuracy and lawfulness of information you enter or import, reviewing extracted data before saving it, protecting access to your device, and keeping secure backups. Do not enter information you are not authorised to use. Do not use the app to store another person’s financial information without an appropriate lawful basis and their required permission.',
            ),
            _LegalSection(
              title: 'SMS, files and automated extraction',
              body: 'SMS reading and file imports are optional. Parsing, OCR, duplicate detection and message classification can fail or misread information. You must review suggested records before accepting them. The app does not guarantee that every message, receipt or statement will be recognised or that security messages will always be classified correctly.',
            ),
            _LegalSection(
              title: 'Backups and security',
              body: 'The app includes local security measures, but no software or storage method can be guaranteed completely secure. Some files and current exported backups are not encrypted. You are responsible for choosing a secure backup destination and preventing unauthorised access to exported files.',
            ),
            _LegalSection(
              title: 'Availability and changes',
              body: 'Features may change, be unavailable on some devices or be discontinued. Keep an independent copy of important information. The developer will not describe planned features as available until they are implemented and tested.',
            ),
            _LegalSection(
              title: 'Intellectual property',
              body: 'The app’s original code, design, text and other materials are protected by applicable intellectual-property law unless stated otherwise. You must not copy, distribute or commercially exploit protected materials without permission. Third-party libraries and assets remain subject to their own licences.',
            ),
            _LegalSection(
              title: 'Liability and consumer rights',
              body: 'Nothing in these terms is intended to exclude a right or remedy that cannot lawfully be excluded under applicable law. Any limitation of liability must be reviewed and drafted to comply with mandatory Sri Lankan law and the actual consumer or business relationship.',
            ),
            _LegalSection(
              title: 'Suspension, termination and complaints',
              body: 'The developer may need to suspend or discontinue the app for security, legal or operational reasons. For support, complaints or legal notices, contact [SUPPORT EMAIL] or [POSTAL ADDRESS]. A complaint-handling process and response timeframe must be set before public distribution.',
            ),
            _LegalSection(
              title: 'Governing law',
              body: 'These draft terms are intended to be governed by the laws of Sri Lanka, subject to mandatory legal protections and the jurisdiction of competent courts. Obtain local legal review before publishing or asking users to accept them.',
            ),
            Text('Draft version: 1 January 2027', style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
}

class _DraftNotice extends StatelessWidget {
  const _DraftNotice();

  @override
  Widget build(BuildContext context) => Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: const Padding(
          padding: EdgeInsets.all(14),
          child: Text(
            'DRAFT — Not ready for public release. The publisher identity, contact details, final data-flow audit and Sri Lankan legal review are still required.',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      );
}

class _LegalSection extends StatelessWidget {
  const _LegalSection({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 7),
            SelectableText(body, style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5)),
          ],
        ),
      );
}
