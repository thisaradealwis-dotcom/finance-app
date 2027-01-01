import '../../records/models/entry.dart';

/// Recorded expenses a new bill photo may belong to: same amount, no photo yet,
/// within three days. Nearest date first.
List<Entry> billCandidates(List<Entry> records, int cents, DateTime date) {
  final day = DateTime.parse(formatDate(date));
  int gap(Entry e) => DateTime.parse(e.date).difference(day).inHours.abs();
  return records
      .where((e) =>
          !e.deleted &&
          !e.isIncome &&
          e.billFile.isEmpty &&
          e.amountCents == cents &&
          gap(e) <= 3 * 24 + 1)
      .toList()
    ..sort((a, b) => gap(a).compareTo(gap(b)));
}

/// Expenses of the last [days] days that have no bill photo and were not marked
/// as fine without one. Loan payments and bank charges have no bill.
List<Entry> billsToMatch(List<Entry> records, Set<String> skipped, DateTime now,
    {int days = 60}) {
  final from = formatDate(DateTime(now.year, now.month, now.day - days));
  return records
      .where((e) =>
          !e.deleted &&
          !e.isIncome &&
          e.billFile.isEmpty &&
          !skipped.contains(e.id) &&
          e.category != 'Loan or lease payment' &&
          e.category != 'Bank charges and interest' &&
          e.date.compareTo(from) >= 0)
      .toList()
    ..sort((a, b) => b.date.compareTo(a.date));
}
