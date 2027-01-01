import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'email.dart';
import 'email_file.dart';
import '../../records/models/entry.dart';

/// Which senders the user trusts, and how to read their emails. A rule is only
/// the words that stand before a value, never program code.
class SenderRule {
  const SenderRule({required this.amountLabel, this.dateLabel = '', this.moneyIn = false, this.shop = ''});

  final String amountLabel;
  final String dateLabel;
  final bool moneyIn;
  final String shop;

  factory SenderRule.fromJson(Map<String, Object?> json) => SenderRule(
        amountLabel: '${json['amountLabel'] ?? ''}',
        dateLabel: '${json['dateLabel'] ?? ''}',
        moneyIn: json['moneyIn'] == true,
        shop: '${json['shop'] ?? ''}',
      );

  Map<String, Object?> toJson() =>
      {'amountLabel': amountLabel, 'dateLabel': dateLabel, 'moneyIn': moneyIn, 'shop': shop};
}

const approved = 'approved';
const rejected = 'rejected';

class SenderChoices {
  SenderChoices({Map<String, String>? status, Map<String, SenderRule>? rules})
      : status = status ?? {},
        rules = rules ?? {};

  /// Sender address to [approved] or [rejected]. Missing means not decided.
  final Map<String, String> status;

  /// Only rules the user has accepted.
  final Map<String, SenderRule> rules;

  factory SenderChoices.decode(String text) {
    final json = jsonDecode(text) as Map<String, Object?>;
    return SenderChoices(
      status: (json['status'] as Map).cast<String, String>(),
      rules: {
        for (final e in (json['rules'] as Map).entries)
          e.key as String: SenderRule.fromJson((e.value as Map).cast<String, Object?>())
      },
    );
  }

  String encode() => jsonEncode({
        'status': status,
        'rules': {for (final e in rules.entries) e.key: e.value.toJson()}
      });

  static Future<File> _file() async => File(p.join(await getDatabasesPath(), 'email_senders.json'));

  static Future<SenderChoices> load() async {
    try {
      final file = await _file();
      return await file.exists() ? SenderChoices.decode(await file.readAsString()) : SenderChoices();
    } catch (_) {
      // No phone underneath, or a damaged file: start again rather than fail.
      return SenderChoices();
    }
  }

  Future<void> save() async {
    final file = await _file();
    final temporary = File('${file.path}.new');
    await temporary.writeAsString(encode(), flush: true);
    await temporary.rename(file.path);
  }
}

const _monthNames = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];

DateTime? _real(int year, int month, int day) {
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date.isAfter(DateTime.now().add(const Duration(days: 1))) ? null : date;
}

/// The date at the start of [text]. 05/03/2026 is read as 5 March.
DateTime? _dateAt(String text) {
  var m = RegExp(r'^\W{0,3}(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(text);
  if (m != null) return _real(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  m = RegExp(r'^\W{0,3}(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})').firstMatch(text);
  if (m != null) return _real(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
  int month(String name) => _monthNames.indexOf(name.substring(0, 3).toLowerCase()) + 1;
  m = RegExp(r'^\W{0,3}(\d{1,2})[ -]([A-Za-z]{3,9})[ ,-]+(\d{4})').firstMatch(text);
  if (m != null && month(m[2]!) > 0) return _real(int.parse(m[3]!), month(m[2]!), int.parse(m[1]!));
  m = RegExp(r'^\W{0,3}([A-Za-z]{3,9}) (\d{1,2}),? (\d{4})').firstMatch(text);
  if (m != null && month(m[1]!) > 0) return _real(int.parse(m[3]!), month(m[1]!), int.parse(m[2]!));
  return null;
}

/// The money record in [message], or null when the rule does not fit it for
/// certain. It never guesses.
Receipt? applyRule(SenderRule rule, EmailMessage message) {
  final label = rule.amountLabel.trim();
  if (label.isEmpty || message.id.isEmpty) return null;
  final body = message.text.replaceAll(RegExp(r'[|*]'), ' ').replaceAll(RegExp(r'\s+'), ' ');
  final amounts = <int>{};
  for (final m in RegExp(
          '${RegExp.escape(label)}\\s*[:\\-]?\\s*(?:LKR|Rs\\.?)?\\s*([\\d,]+(?:\\.\\d{1,2})?)',
          caseSensitive: false)
      .allMatches(body)) {
    final cents = parseCents(m[1]!);
    if (cents != null && cents > 0) amounts.add(cents);
  }
  // Two different amounts after the same words: the rule is not clear enough.
  if (amounts.length != 1) return null;
  DateTime? date;
  final dateLabel = rule.dateLabel.trim();
  if (dateLabel.isEmpty) {
    date = DateTime.tryParse(message.date);
  } else {
    final at = body.toLowerCase().indexOf(dateLabel.toLowerCase());
    if (at >= 0) date = _dateAt(body.substring(at + dateLabel.length).trimLeft());
  }
  if (date == null) return null;
  return Receipt(
    id: 'email-msg-${message.id}',
    amountCents: amounts.single,
    date: date,
    shop: rule.shop.trim().isEmpty ? message.from : rule.shop.trim(),
    category: rule.moneyIn ? 'Other income' : 'Other',
    moneyIn: rule.moneyIn,
  );
}

/// What a file holds once the user's choices are applied.
class SortedEmail {
  final receipts = <FileReceipt>[];

  /// Approved senders' emails that no rule reads: the user types the amount.
  final manual = <EmailMessage>[];

  /// New senders waiting for a decision, with how many emails each sent.
  final waiting = <String, int>{};

  /// Banks and shops listed in the imported sender rules, whose messages have no parsing rule yet.
  /// The user can give them a rule too.
  final noRule = <String, int>{};
}

SortedEmail sortEmail(EmailFile file, SenderChoices choices) {
  final sorted = SortedEmail();
  final builtIn = <String>{};
  for (final item in file.receipts) {
    final id = item.receipt.id;
    builtIn.add(id);
    final sender = id.startsWith('email-pickme-') ? pickMeSender : iPaySender;
    if (choices.status[sender] != rejected) sorted.receipts.add(item);
  }
  for (final m in file.messages) {
    final status = choices.status[m.from];
    if (status == rejected) continue;
    if (m.kind == 'receipt' && readReceipt(m.text, sender: m.from) != null) continue;
    final rule = choices.rules[m.from];
    final receipt = rule == null ? null : applyRule(rule, m);
    if (receipt != null) {
      sorted.receipts
          .add(FileReceipt(receipt, verified: m.verified, fromBank: m.kind == 'bank'));
    } else if (m.kind == 'new' && status != approved) {
      sorted.waiting[m.from] = (sorted.waiting[m.from] ?? 0) + 1;
    } else if (status == approved) {
      sorted.manual.add(m);
    } else {
      sorted.noRule[m.from] = (sorted.noRule[m.from] ?? 0) + 1;
    }
  }
  sorted.receipts.sort((a, b) => b.receipt.date.compareTo(a.receipt.date));
  return sorted;
}
