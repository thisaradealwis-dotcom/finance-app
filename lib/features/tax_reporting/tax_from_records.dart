import '../../entry.dart';

/// Income of one category in one year of assessment.
class TaxRecordTotal {
  TaxRecordTotal(this.category);
  final String category;
  var cents = 0;
  var taxCents = 0;
  var count = 0;
}

/// Income records of one year of assessment, 1 April to 31 March.
class TaxRecords {
  TaxRecords(this.totals, this.months);
  final List<TaxRecordTotal> totals;

  /// How many months of the year have at least one income record.
  final int months;

  static TaxRecords of(List<Entry> entries, int yearStart) {
    final from = '$yearStart-04-01';
    final to = '${yearStart + 1}-03-31';
    final byCategory = <String, TaxRecordTotal>{};
    final months = <String>{};
    for (final e in entries) {
      if (e.deleted || !e.isIncome) continue;
      if (e.date.compareTo(from) < 0 || e.date.compareTo(to) > 0) continue;
      final total = byCategory.putIfAbsent(e.category, () => TaxRecordTotal(e.category));
      // Entry.amountCents is net cash received; add withheld tax back to
      // derive gross income for assessment-year reporting.
      total.cents += e.amountCents + e.taxCents;
      total.taxCents += e.taxCents;
      total.count++;
      months.add(e.date.substring(0, 7));
    }
    final totals = byCategory.values.toList()..sort((a, b) => b.cents.compareTo(a.cents));
    return TaxRecords(totals, months.length);
  }
}

/// Categories that are income for tax unless the user says otherwise. Other
/// income can be a gift or own money moved, and a refund is not income.
const taxableByDefault = {'Salary', 'Bonus or commission', 'Business', 'Interest'};

/// The tax form field a category belongs to.
String taxFieldOf(String category) => switch (category) {
      'Salary' || 'Bonus or commission' => 'employment',
      'Business' => 'business',
      'Interest' || 'Dividends' => 'investment',
      _ => 'other',
    };
