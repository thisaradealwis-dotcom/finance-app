import 'dart:convert';

import 'email.dart';
import 'entry.dart';

/// Reads email exports locally. No network or cloud AI is used here.
class Offer {
  Offer(this.from, this.subject, this.date);
  final String from;
  final String subject;
  final String date;
}

class FileReceipt {
  FileReceipt(
    this.receipt, {
    required this.verified,
    this.fromBank = false,
    this.amountNeedsReview = false,
    this.dateNeedsReview = false,
  });
  final Receipt receipt;
  final bool verified;
  final bool fromBank;
  final bool amountNeedsReview;
  final bool dateNeedsReview;
}

class EmailMessage {
  EmailMessage({
    required this.id,
    required this.kind,
    required this.from,
    required this.subject,
    required this.date,
    required this.text,
    required this.verified,
  });

  final String id;
  final String kind;
  final String from;
  final String subject;
  final String date;
  final String text;
  final bool verified;
}

class EmailFile {
  EmailFile({
    required this.created,
    required this.receipts,
    required this.offers,
    required this.unread,
    this.messages = const [],
    this.suggested = const {},
  });

  final List<EmailMessage> messages;
  final Map<String, Map<String, Object?>> suggested;
  final String created;
  final List<FileReceipt> receipts;
  final List<Offer> offers;
  final Map<String, int> unread;
}

/// Parses the v1 email-message export and the v3 structured finance-record
/// export. Both formats are bounded and validated before they reach review.
EmailFile? parseEmailFile(String text) {
  const maxCharacters = 20 * 1024 * 1024;
  const maxRecords = 2500;
  if (text.isEmpty || text.length > maxCharacters) return null;

  Object? data;
  try {
    data = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (data is! Map || data['app'] != 'my-finance-email') return null;

  bool validDate(String value) {
    if (value.length != 10 ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(value)) {
      return false;
    }
    final parsed = DateTime.tryParse(value);
    return parsed != null && formatDate(parsed) == value;
  }

  bool validEmail(String value) {
    if (value.length > 254 || value.contains(RegExp(r'\s'))) return false;
    final match = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+').firstMatch(value);
    return match != null && match.group(0) == value;
  }

  void markUnread(Map<String, int> unread, String sender) {
    if (sender.isNotEmpty) unread[sender] = (unread[sender] ?? 0) + 1;
  }

  final version = data['version'];
  if (version == 3) {
    final rawRecords = data['records'];
    if (rawRecords is! List || rawRecords.length > maxRecords) return null;
    final imported = <String, FileReceipt>{};
    final unread = <String, int>{};

    for (final raw in rawRecords) {
      if (raw is! Map) continue;
      final type = raw['recordType'];
      if (type == 'promo' || type == 'statement') continue;
      if (type != 'bill' && type != 'transaction') continue;

      final id = raw['id'];
      final sender = raw['sender'];
      final amount = raw['amount'];
      final date = raw['date'];
      final merchant = raw['merchant'];
      final category = raw['category'];
      final direction = raw['direction'];
      final currency = raw['currency'];

      if (id is! String ||
          id.isEmpty ||
          id.length > 256 ||
          sender is! String ||
          !validEmail(sender) ||
          currency != 'LKR') {
        markUnread(unread, sender is String ? sender : '');
        continue;
      }

      final amountValid = amount is num &&
          amount.isFinite &&
          amount > 0 &&
          amount <= 1000000000000 &&
          (amount * 100).round() > 0;
      final dateValid = date is String && validDate(date);
      final merchantValid = merchant is String &&
          merchant.length <= 160 &&
          isSafeReceiptEmailText(merchant);
      final categoryValid = category is String &&
          category.length <= 80 &&
          isSafeReceiptEmailText(category);
      final cents = amountValid ? (amount * 100).round() : 0;
      final dateText = dateValid ? date as String : '';
      final merchantText = merchantValid ? merchant as String : '';
      final categoryText = categoryValid ? category as String : '';
      final parsedDate = dateValid
          ? DateTime.utc(
              int.parse(dateText.substring(0, 4)),
              int.parse(dateText.substring(5, 7)),
              int.parse(dateText.substring(8, 10)),
            )
          : DateTime.now();

      final receipt = Receipt(
        id: 'email-v3-$id',
        amountCents: cents,
        date: parsedDate,
        shop: merchantText.trim().isNotEmpty ? merchantText.trim() : sender,
        category: categoryText.trim().isNotEmpty ? categoryText.trim() : 'Other',
        moneyIn: direction == 'income',
      );
      imported[receipt.id] = FileReceipt(
        receipt,
        verified: raw['verified'] == true,
        amountNeedsReview: !amountValid,
        dateNeedsReview: !dateValid,
      );
      if (!amountValid || !dateValid || !merchantValid || !categoryValid) {
        markUnread(unread, sender);
      }
    }

    final sorted = imported.values.toList()
      ..sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
    final updated = data['updated'];
    return EmailFile(
      created: updated is String && updated.length <= 32 ? updated : '',
      receipts: sorted,
      offers: const [],
      unread: unread,
      messages: const [],
      suggested: const {},
    );
  }

  if (version != 1) return null;
  final rawMessages = data['messages'];
  if (rawMessages is! List || rawMessages.length > maxRecords) return null;

  final receipts = <String, FileReceipt>{};
  final offers = <Offer>[];
  final unread = <String, int>{};
  final kept = <EmailMessage>[];

  for (final raw in rawMessages) {
    if (raw is! Map) continue;
    final kind = raw['kind'];
    final from = raw['from'];
    final id = raw['id'];
    final subject = raw['subject'] ?? '';
    final date = raw['date'] ?? '';
    final body = raw['text'] ?? '';

    if (kind is! String ||
        (kind != 'receipt' && kind != 'bank' && kind != 'offer' && kind != 'new') ||
        from is! String ||
        !validEmail(from) ||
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

    if (id is! String || id.isEmpty || id.length > 256 ||
        body is! String || body.length > 6000) {
      markUnread(unread, from);
      continue;
    }

    if (!isSafeReceiptEmailText(subject) || !isSafeReceiptEmailText(body)) {
      markUnread(unread, from);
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
        fromBank: kind == 'bank',
      );
    } else if (kind != 'new') {
      markUnread(unread, message.from);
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
    // Script-side AI suggestions are deliberately ignored. Sender rules
    // remain local and require the user's approval.
    suggested: const {},
  );
}
