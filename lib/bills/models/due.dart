import '../../records/models/entry.dart';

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

/// Phone reminders for unpaid bills: 3 days before, 1 day before and on the
/// day, at 9 am. Times already past are included, so that a reminder the phone
/// is late with is not cancelled. The phone side schedules only future ones.
List<Map<String, Object>> reminderPlan(List<Due> dues) => [
      for (final due in dues)
        if (!due.paid && !due.deleted)
          for (final (days, label) in const [(3, 'in 3 days'), (1, 'tomorrow'), (0, 'today')])
            {
              // A changed date or amount gives a new key, replacing the old one.
              'key': '${due.id}|$days|${formatDate(due.date)}|${due.amountCents}',
              'title': 'Payment due $label',
              'body': '${due.title}: LKR ${formatCents(due.amountCents)}',
              'millis': DateTime(due.date.year, due.date.month, due.date.day - days, 9)
                  .millisecondsSinceEpoch,
            },
    ];
