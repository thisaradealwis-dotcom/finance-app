import '../../records/models/entry.dart';

/// Simple freedom goals. Rules of thumb, not advice.

/// Average spending of the full months before [now] that have any spending,
/// at most twelve. Null when there is no full month yet.
int? averageMonthlySpending(List<Entry> entries, DateTime now) {
  final current = formatDate(now).substring(0, 7);
  final from = formatDate(DateTime(now.year, now.month - 12)).substring(0, 7);
  final months = <String, int>{};
  for (final e in entries) {
    if (e.deleted || e.isIncome) continue;
    final month = e.date.substring(0, 7);
    if (month.compareTo(current) >= 0 || month.compareTo(from) < 0) continue;
    months[month] = (months[month] ?? 0) + e.amountCents;
  }
  if (months.isEmpty) return null;
  return months.values.reduce((a, b) => a + b) ~/ months.length;
}

/// Money to keep for [months] months without income.
int emergencyTarget(int monthlySpending, int months) => monthlySpending * months;

/// Yearly spending times [times]. 25 times is a common rule of thumb.
int independenceTarget(int monthlySpending, int times) => monthlySpending * 12 * times;

/// From 0 to 1.
double progress(int have, int target) => target <= 0 ? 0 : (have / target).clamp(0, 1).toDouble();
