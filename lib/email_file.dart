import 'dart:convert';

import 'email.dart';
import 'entry.dart';
import 'email_templates.dart';

/// Reads the file made by tool/email_export/Code.gs in the user's own Google
/// account. Nothing here goes online.

class Offer {
  Offer(this.from, this.subject, this.date);
  final String from;
  final String subject;
  final String date;
}

class FileReceipt {
  FileReceipt(this.receipt, {required this.verified, this.sender = ''});
  final Receipt receipt;
  final String sender;

  /// False if Gmail could not confirm who sent it.
  final bool verified;
}

/// An email that is not an offer, kept for the reading rules.
class EmailMessage {
  EmailMessage(
      {required this.id,
      required this.kind,
      required this.from,
      required this.subject,
      required this.date,
      required this.text,
      required this.verified});
  final String id;

  /// 'receipt', 'bank', 'finance' or 'new'.
  final String kind;
  final String from;
  final String subject;
  final String date;
  final String text;
  final bool verified;
}

class EmailFile {
  EmailFile(
      {required this.created,
      required this.receipts,
      required this.offers,
      required this.unread,
      this.messages = const [],
      this.suggested = const {}});

  final List<EmailMessage> messages;

  /// Reading rules the script's AI proposes, by sender. Not used until accepted.
  final Map<String, Map<String, Object?>> suggested;

  /// When the script made the file, so an old one is noticed.
  final String created;
  final List<FileReceipt> receipts;
  final List<Offer> offers;

  /// Emails that could not be read for certain, counted by sender.
  final Map<String, int> unread;
}

/// Null if the selected file is not a bounded, valid export from the script.
EmailFile? parseEmailFile(String text) {
  const maxCharacters = 20 * 1024 * 1024;
  const maxMessages = 2500;
  if (text.isEmpty || text.length > maxCharacters) return null;

  Object? data;
  try {
    data = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (data is! Map ||
      data['app'] != 'my-finance-email' ||
      data['version'] != 1) {
    return null;
  }
  final rawMessages = data['messages'];
  if (rawMessages is! List || rawMessages.length > maxMessages) return null;

  final receipts = <String, FileReceipt>{};
  final offers = <Offer>[];
  final unread = <String, int>{};
  final kept = <EmailMessage>[];

  bool validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && formatDate(parsed) == value;
  }

  void markUnread(String sender) {
    unread[sender] = (unread[sender] ?? 0) + 1;
  }

  for (final raw in rawMessages) {
    if (raw is! Map) continue;
    final kind = raw['kind'];
    final from = raw['from'];
    final id = raw['id'];
    final subject = raw['subject'] ?? '';
    final date = raw['date'] ?? '';
    final body = raw['text'] ?? '';

    if (kind is! String ||
        !{'receipt', 'bank', 'finance', 'offer', 'new'}.contains(kind) ||
        from is! String ||
        from.length > 254 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(from) ||
        subject is! String ||
        subject.length > 200 ||
        date is! String ||
        !validDate(date)) {
      continue;
    }

    if (kind == 'offer') {
      if (isSafeReceiptEmailText(subject)) {
        offers.add(Offer(from, subject, date));
      }
      continue;
    }

    if (id is! String || id.isEmpty || id.length > 256 || body is! String ||
        body.length > 6000) {
      markUnread(from);
      continue;
    }

    final safeSubject = redactSensitiveEmailIdentifiers(subject);
    final safeBody = redactSensitiveEmailIdentifiers(body);

    // Re-check content locally after redacting identifiers not needed for
    // extraction. Credentials and security messages are still rejected.
    if (!isSafeReceiptEmailText(safeSubject) || !isSafeReceiptEmailText(safeBody)) {
      markUnread(from);
      continue;
    }

    final message = EmailMessage(
      id: id,
      kind: kind,
      from: from.toLowerCase(),
      subject: safeSubject,
      date: date,
      text: safeBody,
      verified: raw['verified'] == true,
    );
    kept.add(message);

    final analysis = analyzeEmailTemplate(
      sender: message.from,
      subject: message.subject,
      text: message.text,
      sourceId: message.id,
      verified: message.verified,
    );
    final receipt = readReceipt(message.text, sender: message.from) ?? analysis?.receipt;
    if (receipt != null) {
      receipts[receipt.id] = FileReceipt(
        receipt,
        verified: message.verified,
        sender: message.from,
      );
    } else if (kind != 'new' && analysis == null) {
      markUnread(message.from);
    }
  }

  final sortedReceipts = receipts.values.toList()
    ..sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
  offers.sort((a, b) => b.date.compareTo(a.date));
  kept.sort((a, b) => b.date.compareTo(a.date));

  final created = data['created'];
  return EmailFile(
    created: created is String && created.length <= 32 ? created : '',
    receipts: sortedReceipts,
    offers: offers,
    unread: unread,
    messages: kept,
    // Script-side Gemini suggestions are intentionally ignored. Reading
    // rules are created and accepted locally in the app.
    suggested: const {},
  );
}
