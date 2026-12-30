import 'dart:convert';

import 'email.dart';

/// Reads the file made by tool/email_export/Code.gs in the user's own Google
/// account. Nothing here goes online.

class Offer {
  Offer(this.from, this.subject, this.date);
  final String from;
  final String subject;
  final String date;
}

class FileReceipt {
  FileReceipt(this.receipt, {required this.verified});
  final Receipt receipt;

  /// False if Gmail could not confirm who sent it.
  final bool verified;
}

class EmailFile {
  EmailFile({required this.created, required this.receipts, required this.offers, required this.unread});

  /// When the script made the file, so an old one is noticed.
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
  for (final m in messages) {
    if (m is! Map) continue;
    final kind = m['kind'], from = m['from'], body = m['text'];
    if (kind is! String || from is! String || body is! String) continue;
    if (kind == 'offer') {
      offers.add(Offer(from, '${m['subject'] ?? ''}', '${m['date'] ?? ''}'));
      continue;
    }
    final receipt = kind == 'receipt' ? readReceipt(body, sender: from) : null;
    if (receipt == null) {
      unread[from] = (unread[from] ?? 0) + 1;
    } else {
      receipts[receipt.id] = FileReceipt(receipt, verified: m['verified'] == true);
    }
  }
  final sorted = receipts.values.toList()..sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
  offers.sort((a, b) => b.date.compareTo(a.date));
  return EmailFile(created: '${data['created'] ?? ''}', receipts: sorted, offers: offers, unread: unread);
}
