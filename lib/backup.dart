import 'dart:convert';

import 'due.dart';
import 'entry.dart';

/// All records and bills as text, to move them to a new install or phone.
/// Bill photos are not included.
class Backup {
  Backup(this.entries, this.dues);

  final List<Entry> entries;
  final List<Due> dues;

  String encode() => jsonEncode({
        'app': 'finance_app',
        'format': 1,
        'entries': [for (final e in entries) e.toMap()],
        'dues': [for (final d in dues) d.toMap()],
      });

  /// Throws [FormatException] unless every row in [text] is usable.
  static Backup decode(String text) {
    const bad = FormatException('This is not a complete backup.');
    try {
      final data = jsonDecode(text.trim()) as Map<String, dynamic>;
      if (data['app'] != 'finance_app' || data['format'] != 1) throw bad;
      final entries = <Entry>[];
      for (final row in data['entries'] as List) {
        final e = Entry.fromMap(Map<String, Object?>.from(row as Map));
        if (e.id.isEmpty ||
            e.amountCents <= 0 ||
            e.category.isEmpty ||
            e.taxCents < 0 ||
            !isValidEntryDate(e.date) ||
            e.billFile.contains('..') ||
            e.billFile.contains('/')) {
          throw bad;
        }
        entries.add(e);
      }
      final dues = <Due>[];
      for (final row in data['dues'] as List) {
        final map = Map<String, Object?>.from(row as Map);
        final d = Due.fromMap(map);
        if (d.id.isEmpty || d.amountCents <= 0 || !isValidEntryDate(map['date'] as String)) {
          throw bad;
        }
        dues.add(d);
      }
      return Backup(entries, dues);
    } on TypeError {
      throw bad;
    }
  }
}
