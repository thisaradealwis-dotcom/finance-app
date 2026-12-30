import 'dart:convert';

import 'bill_item.dart';
import 'due.dart';
import 'entry.dart';
import 'matching.dart';

/// True when no backup file was saved in the last seven days.
bool backupIsOld(int lastMillis, DateTime now) =>
    lastMillis <= 0 ||
    now.millisecondsSinceEpoch - lastMillis > const Duration(days: 7).inMilliseconds;

/// Financial records, bills and durable SMS learning metadata as text.
/// EncryptedBackupBundle adds the referenced bill photos before encryption.
class Backup {
  Backup(
    this.entries,
    this.dues, [
    this.links = const [],
    this.accounts = const [],
    this.billItems = const [],
    this.smsSources = const [],
    this.smsSourceRules = const [],
    this.smsTemplates = const [],
    this.smsAudit = const [],
    this.smsOffers = const [],
    this.liabilityPayments = const [],
  ]);

  final List<Entry> entries;
  final List<Due> dues;
  final List<Link> links;

  /// Cards, loans and leases, as stored.
  final List<Map<String, Object?>> accounts;

  /// Verified line items. Their parent expense records remain in [entries].
  final List<BillItemRecord> billItems;

  /// Durable SMS sender choices and user-approved learning metadata.
  /// Raw/transient sms_pending message content is deliberately excluded.
  final List<Map<String, Object?>> smsSources;
  final List<Map<String, Object?>> smsSourceRules;
  final List<Map<String, Object?>> smsTemplates;
  final List<Map<String, Object?>> smsAudit;
  final List<Map<String, Object?>> smsOffers;

  /// Append-only, duplicate-safe repayment history for cards, loans and leases.
  final List<Map<String, Object?>> liabilityPayments;

  /// Returns this backup with remapped entries while retaining every other
  /// durable dataset. Used when attachment filenames must be collision-safe.
  Backup withEntries(List<Entry> replacementEntries) => Backup(
        replacementEntries,
        dues,
        links,
        accounts,
        billItems,
        smsSources,
        smsSourceRules,
        smsTemplates,
        smsAudit,
        smsOffers,
        liabilityPayments,
      );

  String encode() => jsonEncode({
        'app': 'finance_app',
        'format': 1,
        'entries': [for (final e in entries) e.toMap()],
        'dues': [for (final d in dues) d.toMap()],
        'links': [for (final l in links) l.toMap()],
        'accounts': accounts,
        'bill_items': [for (final item in billItems) item.toMap()],
        'sms_sources': smsSources,
        'sms_source_rules': smsSourceRules,
        'sms_templates': smsTemplates,
        'sms_audit': smsAudit,
        'sms_offers': smsOffers,
        'liability_payments': liabilityPayments,
      });

  /// Throws [FormatException] unless every row is usable and uniquely keyed.
  static Backup decode(String text) {
    const bad = FormatException('This is not a complete or valid backup.');
    try {
      if (text.length > 20 * 1000 * 1000) throw bad;
      final data = jsonDecode(text.trim()) as Map<String, dynamic>;
      if (data['app'] != 'finance_app' ||
          data['format'] != 1 ||
          data['entries'] is! List ||
          data['dues'] is! List) {
        throw bad;
      }

      bool validFlag(Object? value) => value is int && (value == 0 || value == 1);
      bool validInt(Object? value) => value is int;
      bool onlyKeys(Map<String, Object?> row, Set<String> allowed) =>
          row.keys.every(allowed.contains);

      final entries = <Entry>[];
      final entryIds = <String>{};
      for (final row in data['entries'] as List) {
        final map = Map<String, Object?>.from(row as Map);
        if (map['id'] is! String ||
            !validFlag(map['is_income']) ||
            !validInt(map['amount_cents']) ||
            map['category'] is! String ||
            map['date'] is! String ||
            (map['note'] != null && map['note'] is! String) ||
            !validInt(map['tax_cents']) ||
            (map['bill_file'] != null && map['bill_file'] is! String) ||
            !validInt(map['updated_at']) ||
            !validFlag(map['deleted'])) {
          throw bad;
        }
        final e = Entry.fromMap(map);
        final safeBillName = e.billFile.isEmpty ||
            (RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(e.billFile) &&
                !e.billFile.contains('..'));
        if (e.id.trim().isEmpty ||
            !entryIds.add(e.id) ||
            e.amountCents <= 0 ||
            e.category.trim().isEmpty ||
            e.taxCents < 0 ||
            (!e.isIncome && e.taxCents != 0) ||
            (e.isIncome && e.taxCents > e.amountCents) ||
            e.updatedAt < 0 ||
            !isValidEntryDate(e.date) ||
            !safeBillName) {
          throw bad;
        }
        entries.add(e);
      }

      final dues = <Due>[];
      final dueIds = <String>{};
      for (final row in data['dues'] as List) {
        final map = Map<String, Object?>.from(row as Map);
        if (map['id'] is! String ||
            map['title'] is! String ||
            !validInt(map['amount_cents']) ||
            map['date'] is! String ||
            (map['minimum_cents'] != null && !validInt(map['minimum_cents'])) ||
            !validFlag(map['paid']) ||
            !validFlag(map['deleted']) ||
            !validInt(map['updated_at'])) {
          throw bad;
        }
        final d = Due.fromMap(map);
        if (d.id.trim().isEmpty ||
            !dueIds.add(d.id) ||
            d.title.trim().isEmpty ||
            d.amountCents <= 0 ||
            (d.minimumCents != null &&
                (d.minimumCents! < 0 || d.minimumCents! > d.amountCents)) ||
            d.updatedAt < 0 ||
            !isValidEntryDate(map['date'] as String)) {
          throw bad;
        }
        dues.add(d);
      }

      // Older backups have no statement lines or bill item lines.
      final links = <Link>[];
      final linkIds = <String>{};
      for (final row in (data['links'] ?? const []) as List) {
        final map = Map<String, Object?>.from(row as Map);
        if (!validFlag(map['money_in'])) throw bad;
        final l = Link.fromMap(map);
        if (l.id.isEmpty ||
            !linkIds.add(l.id) ||
            l.cents <= 0 ||
            !linkStates.contains(l.status) ||
            !isValidEntryDate(l.date)) {
          throw bad;
        }
        links.add(l);
      }

      final accounts = <Map<String, Object?>>[];
      for (final row in (data['accounts'] ?? const []) as List) {
        final map = Map<String, Object?>.from(row as Map);
        if (map['id'] is! String || !validInt(map['updated_at'])) throw bad;
        accounts.add(map);
      }

      final items = <BillItemRecord>[];
      final itemIds = <String>{};
      final entryById = {for (final entry in entries) entry.id: entry};
      final itemTotals = <String, int>{};
      for (final row in (data['bill_items'] ?? const []) as List) {
        final map = Map<String, Object?>.from(row as Map);
        if (map['id'] is! String ||
            map['entry_id'] is! String ||
            map['description'] is! String ||
            map['category'] is! String ||
            !validInt(map['quantity']) ||
            !validInt(map['amount_cents']) ||
            (map['unit_price_cents'] != null &&
                !validInt(map['unit_price_cents'])) ||
            !validInt(map['updated_at']) ||
            !validFlag(map['verified']) ||
            map['verified'] != 1 ||
            !validFlag(map['is_adjustment'])) {
          throw bad;
        }
        final item = BillItemRecord.fromMap(map);
        final parent = entryById[item.entryId];
        if (item.id.trim().isEmpty ||
            !itemIds.add(item.id) ||
            parent == null ||
            parent.isIncome ||
            parent.billFile.isEmpty ||
            item.description.trim().isEmpty ||
            item.category.trim().isEmpty ||
            item.quantity < 1 ||
            item.quantity > 999 ||
            item.amountCents == 0 ||
            (!item.isAdjustment && item.amountCents < 0) ||
            (item.unitPriceCents != null && item.unitPriceCents! <= 0) ||
            item.updatedAt < 0 ||
            !item.verified) {
          throw bad;
        }
        items.add(item);
        itemTotals[item.entryId] = (itemTotals[item.entryId] ?? 0) + item.amountCents;
      }
      for (final entry in entries) {
        final itemTotal = itemTotals[entry.id];
        if (itemTotal != null && itemTotal != entry.amountCents) throw bad;
      }

      List<Map<String, Object?>> readRows(String key) {
        final raw = data[key] ?? const [];
        if (raw is! List) throw bad;
        return raw.map((row) {
          if (row is! Map) throw bad;
          return Map<String, Object?>.from(row);
        }).toList();
      }

      final smsSources = readRows('sms_sources');
      final sourceIds = <String>{};
      for (final row in smsSources) {
        final sender = row['sender_key'];
        final name = row['display_name'];
        final status = row['status'];
        final updated = row['updated_at'];
        if (!onlyKeys(row, const {'sender_key', 'display_name', 'status', 'updated_at'}) ||
            sender is! String || sender.trim().isEmpty ||
            name is! String || name.trim().isEmpty ||
            status is! String ||
            !const {'pending', 'approved', 'paused', 'blocked'}.contains(status) ||
            updated is! int || updated < 0 ||
            !sourceIds.add(sender)) {
          throw bad;
        }
      }

      const validSmsKinds = {'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer', 'refundOrReversal', 'cardRepayment', 'billNotice', 'security', 'unknown'};
      const validTemplateKinds = {'purchase', 'billPayment', 'incomingTransfer', 'outgoingTransfer', 'refundOrReversal', 'cardRepayment', 'billNotice'};
      final smsSourceRules = readRows('sms_source_rules');
      final ruleIds = <String>{};
      for (final row in smsSourceRules) {
        final sender = row['sender_key'];
        final kind = row['message_kind'];
        final action = row['action'];
        final updated = row['updated_at'];
        if (!onlyKeys(row, const {'sender_key', 'message_kind', 'action', 'updated_at'}) ||
            sender is! String || sender.trim().isEmpty ||
            kind is! String || !validSmsKinds.contains(kind) ||
            action is! String ||
            !const {'allow', 'review', 'ignore'}.contains(action) ||
            (kind == 'security' && action != 'ignore') ||
            updated is! int || updated < 0 ||
            !ruleIds.add('$sender|$kind')) {
          throw bad;
        }
      }

      final smsTemplates = readRows('sms_templates');
      final templateIds = <String>{};
      for (final row in smsTemplates) {
        final sender = row['sender_key'];
        final fingerprint = row['fingerprint'];
        final kind = row['message_kind'];
        final approved = row['approved'];
        final sample = row['sample_masked'];
        final updated = row['updated_at'];
        if (!onlyKeys(row, const {'sender_key', 'fingerprint', 'message_kind', 'approved', 'sample_masked', 'updated_at'}) ||
            sender is! String || sender.trim().isEmpty ||
            fingerprint is! String || fingerprint.trim().isEmpty ||
            kind is! String || !validTemplateKinds.contains(kind) ||
            !validFlag(approved) ||
            sample is! String ||
            updated is! int || updated < 0 ||
            !templateIds.add('$sender|$fingerprint')) {
          throw bad;
        }
      }

      final smsAudit = readRows('sms_audit');
      final auditIds = <String>{};
      for (final row in smsAudit) {
        final id = row['id'];
        final sender = row['sender_key'];
        final fingerprint = row['fingerprint'];
        final kind = row['message_kind'];
        final decision = row['decision'];
        final reason = row['reason'];
        final occurred = row['occurred_at'];
        if (!onlyKeys(row, const {'id', 'sender_key', 'fingerprint', 'message_kind', 'decision', 'reason', 'occurred_at'}) ||
            id is! String || id.trim().isEmpty ||
            sender is! String || sender.trim().isEmpty ||
            fingerprint is! String || fingerprint.trim().isEmpty ||
            kind is! String || kind.trim().isEmpty ||
            decision is! String || decision.trim().isEmpty ||
            reason is! String ||
            occurred is! int || occurred < 0 ||
            !auditIds.add(id)) {
          throw bad;
        }
      }

      final smsOffers = readRows('sms_offers');
      final offerIds = <String>{};
      for (final row in smsOffers) {
        final id = row['id'];
        final sender = row['sender_key'];
        final fingerprint = row['fingerprint'];
        final received = row['received_at'];
        final body = row['masked_body'];
        final dismissed = row['dismissed'];
        if (!onlyKeys(row, const {'id', 'sender_key', 'fingerprint', 'received_at', 'masked_body', 'dismissed'}) ||
            id is! String || id.trim().isEmpty ||
            sender is! String || sender.trim().isEmpty ||
            fingerprint is! String || fingerprint.trim().isEmpty ||
            received is! int || received < 0 ||
            body is! String ||
            !validFlag(dismissed) ||
            !offerIds.add(id)) {
          throw bad;
        }
      }

      final liabilityPayments = readRows('liability_payments');
      final paymentIds = <String>{};
      final paymentFingerprints = <String>{};
      final accountsById = <String, Map<String, Object?>>{};
      for (final account in accounts) {
        final accountId = account['id'];
        if (accountId is String) accountsById[accountId] = account;
      }
      for (final row in liabilityPayments) {
        final id = row['id'];
        final accountId = row['account_id'];
        final fingerprint = row['source_fingerprint'];
        final kind = row['payment_kind'];
        final amount = row['amount_cents'];
        final principal = row['principal_cents'];
        final interest = row['interest_cents'];
        final date = row['occurred_on'];
        final interestEntryId = row['interest_entry_id'];
        final created = row['created_at'];
        if (!onlyKeys(row, const {
              'id', 'account_id', 'source_fingerprint', 'payment_kind',
              'amount_cents', 'principal_cents', 'interest_cents',
              'occurred_on', 'interest_entry_id', 'created_at',
            }) ||
            id is! String || id.trim().isEmpty ||
            accountId is! String || accountId.trim().isEmpty ||
            fingerprint is! String || fingerprint.trim().isEmpty ||
            !const {'cardRepayment', 'loanRepayment'}.contains(kind) ||
            amount is! int || amount <= 0 ||
            principal is! int || principal < 0 ||
            interest is! int || interest < 0 ||
            principal + interest != amount ||
            date is! String || !isValidEntryDate(date) ||
            (interestEntryId != null && interestEntryId is! String) ||
            created is! int || created < 0 ||
            !paymentIds.add(id) ||
            !paymentFingerprints.add(fingerprint)) {
          throw bad;
        }
        final account = accountsById[accountId];
        if (account == null) throw bad;
        final accountType = account['account_type'];
        if ((kind == 'cardRepayment' &&
                (accountType != 'creditCard' || principal != amount || interest != 0)) ||
            (kind == 'loanRepayment' &&
                accountType != 'loan' && accountType != 'lease')) {
          throw bad;
        }
        if (interest > 0) {
          final matchingEntries = entries
              .where((entry) => entry.id == interestEntryId)
              .toList();
          if (matchingEntries.length != 1) throw bad;
          final interestEntry = matchingEntries.single;
          if (interestEntry.isIncome ||
              interestEntry.amountCents != interest ||
              interestEntry.category != 'Bank charges and interest' ||
              interestEntry.date != date) {
            throw bad;
          }
        } else if (interestEntryId != null) {
          throw bad;
        }
      }

      return Backup(
        entries, dues, links, accounts, items,
        smsSources, smsSourceRules, smsTemplates, smsAudit, smsOffers,
        liabilityPayments,
      );
    } on TypeError {
      throw bad;
    } on FormatException {
      rethrow;
    } on ArgumentError {
      throw bad;
    }
  }
}
