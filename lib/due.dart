import 'entry.dart';

/// Money still to be paid.
class Due {
  Due({
    required this.id,
    required this.title,
    required this.amountCents,
    required this.date,
    this.minimumCents,
    this.paid = false,
    this.deleted = false,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final int amountCents;
  final DateTime date;
  final int? minimumCents;
  final bool paid;
  final bool deleted;
  final int updatedAt;

  /// Whole days from [today] to the due date. Negative once it has passed.
  int daysLeft(DateTime today) => DateTime.utc(date.year, date.month, date.day)
      .difference(DateTime.utc(today.year, today.month, today.day))
      .inDays;

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'amount_cents': amountCents,
        'date': formatDate(date),
        'minimum_cents': minimumCents,
        'paid': paid ? 1 : 0,
        'deleted': deleted ? 1 : 0,
        'updated_at': updatedAt,
      };

  factory Due.fromMap(Map<String, Object?> m) => Due(
        id: m['id'] as String,
        title: m['title'] as String,
        amountCents: m['amount_cents'] as int,
        date: DateTime.parse(m['date'] as String),
        minimumCents: m['minimum_cents'] as int?,
        paid: m['paid'] == 1,
        deleted: m['deleted'] == 1,
        updatedAt: m['updated_at'] as int,
      );
}

/// Local reminder time: 9:00 am on the calendar day before the bill is due.
DateTime dueReminderTime(Due due) =>
    DateTime(due.date.year, due.date.month, due.date.day - 1, 9);
