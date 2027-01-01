import '../models/entry.dart';

/// All records as CSV text, oldest first. Bill photos are not included.
String toCsv(List<Entry> entries) {
  final sorted = List<Entry>.of(entries)..sort((a, b) => a.date.compareTo(b.date));
  final lines = ['Date,Type,Category,Amount LKR,Tax deducted LKR,Note,Has bill photo'];
  for (final e in sorted) {
    lines.add([
      e.date,
      e.isIncome ? 'Income' : 'Expense',
      _cell(e.category),
      _plain(e.amountCents),
      _plain(e.taxCents),
      _cell(e.note),
      e.billFile.isEmpty ? 'No' : 'Yes',
    ].join(','));
  }
  return lines.join('\n');
}

String _plain(int cents) => formatCents(cents).replaceAll(',', '');

/// Quotes text, and stops a spreadsheet from running it as a formula.
String _cell(String text) {
  final safe = RegExp(r'^[\u0000-\u0020]*[=+\-@]').hasMatch(text) ? "'$text" : text;
  return '"${safe.replaceAll('"', '""')}"';
}
