import 'dart:convert';

import 'email.dart';
import 'entry.dart';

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

  /// 'receipt', 'bank' or 'new' (a sender the script was not told about).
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
  if (data is! Map || data['app'] != 'my-finance-email') return null;
  final version = data['version'];
  if (version == 3) {
    // Structured v3 exports contain finance records rather than raw messages.
    // Import transactions and bills only; each row still requires user review.
    final rawRecords = data['records'];
    if (rawRecords is! List || rawRecords.length > maxMessages) return null;
    final imported = <String, FileReceipt>{};
    final unreadV3 = <String, int>{};
    bool validV3Date(String value) {
      if (value.length != 10 || !RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(value)) return false;
      final parsed = DateTime.tryParse(value);
      return parsed != null && formatDate(parsed) == value;
    }
    for (final raw in rawRecords) {
      if (raw is! Map) continue;
      final type = raw['recordType'];
      if (type == 'promo' || type == 'statement') continue;
      final id = raw['id'];
      final sender = raw['sender'];
      final amount = raw['amount'];
      final date = raw['date'];
      final merchant = raw['merchant'];
      final category = raw['category'];
      final direction = raw['direction'];
      final currency = raw['currency'];
      final emailMatch = sender is String
          ? RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+').firstMatch(sender)
          : null;
      if (id is! String || id.isEmpty || id.length > 256 ||
          sender is! String || sender.length > 254 ||
          emailMatch == null || emailMatch.group(0) != sender ||
          currency != 'LKR' ||
          amount is! num || !amount.isFinite || amount <= 0 ||
          date is! String || !validV3Date(date) ||
          direction is! String || (direction != 'income' && direction != 'expense') ||
          merchant is! String || merchant.length > 160 ||
          category is! String || category.length > 80) {
        if (sender is String && sender.isNotEmpty) {
          unreadV3[sender] = (unreadV3[sender] ?? 0) + 1;
        }
        continue;
      }
      final cents = (amount * 100).round();
      if (cents <= 0) {
        unreadV3[sender] = (unreadV3[sender] ?? 0) + 1;
        continue;
      }
      final receipt = Receipt(
        id: 'email-v3-$id',
        amountCents: cents,
        date: DateTime.utc(
          int.parse(date.substring(0, 4)),
          int.parse(date.substring(5, 7)),
          int.parse(date.substring(8, 10)),
        ),
        shop: merchant.trim().isEmpty ? sender : merchant.trim(),
        category: category.trim().isEmpty ? 'Other' : category.trim(),
        moneyIn: direction == 'income',
      );
      imported[receipt.id] = FileReceipt(receipt, verified: raw['verified'] == true);
    }
    final sortedV3 = imported.values.toList()
      ..sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
    final updated = data['updated'];
    return EmailFile(
      created: updated is String && updated.length <= 32 ? updated : '',
      receipts: sortedV3,
      offers: const [],
      unread: unreadV3,
      messages: const [],
      suggested: const {},
    );
  }
  if (version != 1) return null;
  final receipts = <String, FileReceipt>{};
    final unread = <String, int>{};
    bool validDate(String value) {
      if (!RegExp(r'^\\d{4}-\\d{2}-\\d{2}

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
        !{'receipt', 'bank', 'offer', 'new'}.contains(kind) ||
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

    // Re-check the content locally. Unsafe messages are discarded, not shown
    // to the review UI and never eligible for transaction creation.
    // Subjects are user-visible metadata too. Reject credential or account
    // details there just as strictly as in the message body.
    if (!isSafeReceiptEmailText(subject) || !isSafeReceiptEmailText(body)) {
      markUnread(from);
      continue;
    }

    final message = EmailMessage(
      id: id,
      kind: kind,
      from: from.toLowerCase(),
      subject: subject,
      date: date,
      text: body,
      verified: raw['verified'] == true,
    );
    kept.add(message);

    final receipt = kind == 'receipt'
        ? readReceipt(body, sender: message.from)
        : null;
    if (receipt != null) {
      receipts[receipt.id] = FileReceipt(
        receipt,
        verified: message.verified,
      );
    } else if (kind != 'new') {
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
).hasMatch(value)) return false;
      final parsed = DateTime.tryParse(value);
      return parsed != null && formatDate(parsed) == value;
    }
    for (final raw in rawRecords) {
      if (raw is! Map) continue;
      final type = raw['recordType'];
      if (type == 'promo' || type == 'statement') continue;
      final id = raw['id'];
      final sender = raw['sender'];
      final amount = raw['amount'];
      final date = raw['date'];
      final merchant = raw['merchant'];
      final category = raw['category'];
      final direction = raw['direction'];
      if (id is! String || id.isEmpty || id.length > 256 ||
          sender is! String || sender.length > 254 ||
          !RegExp(r'^[^\\s@]+@[^\\s@]+\\.[^\\s@]+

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
        !{'receipt', 'bank', 'offer', 'new'}.contains(kind) ||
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

    // Re-check the content locally. Unsafe messages are discarded, not shown
    // to the review UI and never eligible for transaction creation.
    // Subjects are user-visible metadata too. Reject credential or account
    // details there just as strictly as in the message body.
    if (!isSafeReceiptEmailText(subject) || !isSafeReceiptEmailText(body)) {
      markUnread(from);
      continue;
    }

    final message = EmailMessage(
      id: id,
      kind: kind,
      from: from.toLowerCase(),
      subject: subject,
      date: date,
      text: body,
      verified: raw['verified'] == true,
    );
    kept.add(message);

    final receipt = kind == 'receipt'
        ? readReceipt(body, sender: message.from)
        : null;
    if (receipt != null) {
      receipts[receipt.id] = FileReceipt(
        receipt,
        verified: message.verified,
      );
    } else if (kind != 'new') {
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
).hasMatch(sender) ||
          amount is! num || !amount.isFinite || amount <= 0 ||
          date is! String || !validDate(date) ||
          direction is! String || !{'income', 'expense'}.contains(direction) ||
          merchant is! String || merchant.length > 160 ||
          category is! String || category.length > 80) {
        if (sender is String && sender.isNotEmpty) {
          unread[sender] = (unread[sender] ?? 0) + 1;
        }
        continue;
      }
      final cents = (amount * 100).round();
      if (cents <= 0) {
        unread[sender] = (unread[sender] ?? 0) + 1;
        continue;
      }
      final receipt = Receipt(
        id: 'email-v3-$id',
        amountCents: cents,
        date: DateTime.utc(int.parse(date.substring(0, 4)),
            int.parse(date.substring(5, 7)), int.parse(date.substring(8, 10))),
        shop: merchant.trim().isEmpty ? sender : merchant.trim(),
        category: category.trim().isEmpty ? 'Other' : category.trim(),
        moneyIn: direction == 'income',
      );
      receipts[receipt.id] = FileReceipt(receipt, verified: raw['verified'] == true);
    }
    final sorted = receipts.values.toList()
      ..sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
    final created = data['updated'];
    return EmailFile(
      created: created is String && created.length <= 32 ? created : '',
      receipts: sorted,
      offers: const [],
      unread: unread,
      messages: const [],
      suggested: const {},
    );
  }
  if (version != 1) return null;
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
        !{'receipt', 'bank', 'offer', 'new'}.contains(kind) ||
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

    // Re-check the content locally. Unsafe messages are discarded, not shown
    // to the review UI and never eligible for transaction creation.
    // Subjects are user-visible metadata too. Reject credential or account
    // details there just as strictly as in the message body.
    if (!isSafeReceiptEmailText(subject) || !isSafeReceiptEmailText(body)) {
      markUnread(from);
      continue;
    }

    final message = EmailMessage(
      id: id,
      kind: kind,
      from: from.toLowerCase(),
      subject: subject,
      date: date,
      text: body,
      verified: raw['verified'] == true,
    );
    kept.add(message);

    final receipt = kind == 'receipt'
        ? readReceipt(body, sender: message.from)
        : null;
    if (receipt != null) {
      receipts[receipt.id] = FileReceipt(
        receipt,
        verified: message.verified,
      );
    } else if (kind != 'new') {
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
