import 'dart:convert';

import '../bills/models/bill_item.dart';
import '../bills/models/due.dart';
import '../records/models/entry.dart';
import '../records/matching/matching.dart';

/// True when no backup file was saved in the last seven days.
bool backupIsOld(int lastMillis, DateTime now) =>
    lastMillis <= 0 ||
    now.millisecondsSinceEpoch - lastMillis > const Duration(days: 7).inMilliseconds;

/// All records and bills as text, to move them to a new install or phone.
/// Bill photos travel beside this text in the backup zip file.
class Backup {
  Backup(
    this.entries,
    this.dues, [
    this.links = const [],
    this.accounts = const [],
    this.billItems = const [],
    this.extras = const {},
  ]);

  final List<Entry> entries;
  final List<Due> dues;
  final List<Link> links;

  /// Cards, loans and leases, as stored.
  final List<Map<String, Object?>> accounts;

  /// Verified line items. Their parent expense records remain in [entries].
  final List<BillItemRecord> billItems;

  /// Local accounting accounts, ledger events and statement-reconciliation
  /// evidence, plus SMS choices/offers by table name and settings files under
  /// "files". Older backups may not contain these extras.
  final Map<String, Object?> extras;

  Backup withFiles(Map<String, String> files) => Backup(entries, dues, links,
      accounts, billItems, {...extras, if (files.isNotEmpty) 'files': files});

  /// The settings files held, keeping only text.
  Map<String, String> get files => {
        for (final f in ((extras['files'] is Map ? extras['files'] as Map : const {})).entries)
          if (f.key is String && f.value is String) f.key as String: f.value as String
      };

  String encode() => jsonEncode({
        'app': 'finance_app',
        'format': 1,
        'entries': [for (final e in entries) e.toMap()],
        'dues': [for (final d in dues) d.toMap()],
        'links': [for (final l in links) l.toMap()],
        'accounts': accounts,
        'bill_items': [for (final item in billItems) item.toMap()],
        if (extras.isNotEmpty) 'extras': extras,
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

      final extras = data['extras'];
      return Backup(entries, dues, links, accounts, items,
          extras is Map ? Map<String, Object?>.from(extras) : const {});
    } on TypeError {
      throw bad;
    } on FormatException {
      rethrow;
    } on ArgumentError {
      throw bad;
    }
  }
}
