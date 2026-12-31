import 'dart:math';

/// One income or expense record.
///
/// Money is kept as whole cents, so totals never drift. `id`, `updatedAt` and
/// `deleted` are there so two phones can be synced later without duplicates.
class Entry {
  Entry({
    required this.id,
    required this.isIncome,
    required this.amountCents,
    required this.category,
    required this.date,
    this.note = '',
    this.taxCents = 0,
    this.billFile = '',
    required this.updatedAt,
    this.deleted = false,
  });

  final String id;
  final bool isIncome;
  final int amountCents;
  final String category;

  /// Stored as YYYY-MM-DD.
  final String date;
  final String note;

  /// Tax withheld from gross income. For income records, amountCents is the
  /// net cash received; gross income is amountCents + taxCents.
  final int taxCents;

  /// File name of the bill photo, empty if none.
  final String billFile;
  final int updatedAt;
  final bool deleted;

  Map<String, Object?> toMap() => {
        'id': id,
        'is_income': isIncome ? 1 : 0,
        'amount_cents': amountCents,
        'category': category,
        'date': date,
        'note': note,
        'tax_cents': taxCents,
        'bill_file': billFile,
        'updated_at': updatedAt,
        'deleted': deleted ? 1 : 0,
      };

  factory Entry.fromMap(Map<String, Object?> m) => Entry(
        id: m['id'] as String,
        isIncome: m['is_income'] == 1,
        amountCents: (m['amount_cents'] as num).toInt(),
        category: m['category'] as String,
        date: m['date'] as String,
        note: (m['note'] as String?) ?? '',
        taxCents: ((m['tax_cents'] as num?) ?? 0).toInt(),
        billFile: (m['bill_file'] as String?) ?? '',
        updatedAt: ((m['updated_at'] as num?) ?? 0).toInt(),
        deleted: m['deleted'] == 1,
      );
}

const expenseCategories = [
  'Food',
  'Transport',
  'Rent',
  'Utilities',
  'Phone and internet',
  'Health',
  'Family',
  'Education',
  'Shopping',
  'Entertainment',
  'Loan or lease payment',
  'Bank charges and interest',
  'Other',
];

const incomeCategories = [
  'Salary',
  'Bonus or commission',
  'Business',
  'Interest',
  'Dividends',
  'Refund or cashback',
  'Other income',
];

String newId() {
  final random = Random.secure();
  final tail = List.generate(8, (_) => random.nextInt(16).toRadixString(16)).join();
  return '${DateTime.now().microsecondsSinceEpoch}-$tail';
}

/// Reads "1,250.50" as 125050. Returns null if it is not a valid amount.
int? parseCents(String text) {
  final clean = text.trim();
  // Accept plain digits or correctly grouped thousands only.
  final match = RegExp(
    r'^(?:(\d{1,9})|(\d{1,3}(?:,\d{3})+))(?:\.(\d{1,2}))?$',
  ).firstMatch(clean);
  if (match == null) return null;
  final rupees = int.parse((match.group(1) ?? match.group(2)!).replaceAll(',', ''));
  final cents = int.parse((match.group(3) ?? '').padRight(2, '0'));
  return rupees * 100 + cents;
}

/// Writes 125050 as "1,250.50".
String formatCents(int cents) {
  final sign = cents < 0 ? '-' : '';
  final value = cents.abs();
  final rupees = (value ~/ 100).toString().replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+(?!\d))'),
        (_) => ',',
      );
  return '$sign$rupees.${(value % 100).toString().padLeft(2, '0')}';
}

String formatDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Strictly validates a YYYY-MM-DD date without DateTime's rollover behaviour.
bool isValidEntryDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return false;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day;
}
