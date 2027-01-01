import 'dart:convert';

import 'email.dart';

/// Reads the file made by a user-selected local file. Nothing here goes online.

class Offer {
  Offer(this.from, this.subject, this.date);
  final String from;
  final String subject;
  final String date;
}

class FileReceipt {
  FileReceipt(this.receipt, {required this.verified, this.fromBank = false});
  final Receipt receipt;

  /// Read from a bank's email: it may be a card payment or own money moved.
  final bool fromBank;

  /// False when the imported file does not mark the sender as verified.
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

  /// 'receipt', 'bank' or 'new' (a sender not present in the imported rules).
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

  /// Reading rules included in the imported file, by sender. Not used until accepted.
  final Map<String, Map<String, Object?>> suggested;

  /// When the imported file was created, so an old file can be identified.
  final String created;
  final List<FileReceipt> receipts;
  final List<Offer> offers;

  /// Emails that could not be read for certain, counted by sender.
  final Map<String, int> unread;
}

/// Null if the text is not such a file.
EmailFile? parseEmailFile(String text) {
  Object? data;
  try {
    data = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (data is! Map || data['app'] != 'my-finance-email' || data['version'] != 1) return null;
  final messages = data['messages'];
  if (messages is! List) return null;
  final receipts = <String, FileReceipt>{};
  final offers = <Offer>[];
  final unread = <String, int>{};
  final kept = <EmailMessage>[];
  for (final m in messages) {
    if (m is! Map) continue;
    final kind = m['kind'], from = m['from'], body = m['text'];
    if (kind is! String || from is! String || body is! String) continue;
    if (kind == 'offer') {
      offers.add(Offer(from, '${m['subject'] ?? ''}', '${m['date'] ?? ''}'));
      continue;
    }
    kept.add(EmailMessage(
        id: '${m['id'] ?? ''}',
        kind: kind,
        from: from,
        subject: '${m['subject'] ?? ''}',
        date: '${m['date'] ?? ''}',
        text: body,
        verified: m['verified'] == true));
    final receipt = kind == 'receipt' ? readReceipt(body, sender: from) : null;
    if (receipt == null && kind == 'new') continue;
    if (receipt == null) {
      unread[from] = (unread[from] ?? 0) + 1;
    } else {
      receipts[receipt.id] = FileReceipt(receipt, verified: m['verified'] == true);
    }
  }
  final sorted = receipts.values.toList()..sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
  offers.sort((a, b) => b.date.compareTo(a.date));
  final rules = data['rules'];
  kept.sort((a, b) => b.date.compareTo(a.date));
  return EmailFile(
      created: '${data['created'] ?? ''}',
      receipts: sorted,
      offers: offers,
      unread: unread,
      messages: kept,
      suggested: {
        if (rules is Map)
          for (final e in rules.entries)
            if (e.value is Map) '${e.key}': (e.value as Map).cast<String, Object?>()
      });
}
