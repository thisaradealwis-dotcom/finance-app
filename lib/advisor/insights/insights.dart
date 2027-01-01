import '../../records/models/entry.dart';

/// One thing worth checking, worked out on the phone from saved records.
class Insight {
  Insight(this.title, this.detail);
  final String title;
  final String detail;
}

/// Words that appear in many payment notes and say nothing about the shop.
const _common = {
  'purchase', 'payment', 'transfer', 'online', 'lanka', 'colombo', 'bill',
  'card', 'ride', 'food', 'other', 'from', 'bank', 'with', 'fund', 'mobile',
  'pvt', 'limited', 'store', 'shop',
};

/// Spending worth a second look, and saved offers from shops the user pays.
/// [offers] are masked texts of offer messages.
List<Insight> insights(List<Entry> records, List<String> offers, DateTime now) {
  final found = <Insight>[];
  final spent = records.where((e) => !e.deleted && !e.isIncome).toList();
  String month(DateTime d) => formatDate(d).substring(0, 7);
  String since(int days) => formatDate(DateTime(now.year, now.month, now.day - days));

  // A category well above its average of the three months before.
  final current = month(now);
  final before = {for (var i = 1; i <= 3; i++) month(DateTime(now.year, now.month - i))};
  final monthsSeen = {
    for (final e in spent)
      if (before.contains(e.date.substring(0, 7))) e.date.substring(0, 7)
  }.length;
  final thisMonth = <String, int>{};
  final earlier = <String, int>{};
  for (final e in spent) {
    final m = e.date.substring(0, 7);
    if (m == current) thisMonth[e.category] = (thisMonth[e.category] ?? 0) + e.amountCents;
    if (before.contains(m)) earlier[e.category] = (earlier[e.category] ?? 0) + e.amountCents;
  }
  for (final c in thisMonth.entries) {
    final average = monthsSeen == 0 ? 0 : (earlier[c.key] ?? 0) ~/ monthsSeen;
    if (average > 0 && c.value > average * 13 ~/ 10 && c.value - average >= 200000) {
      found.add(Insight('${c.key} is higher this month',
          'LKR ${formatCents(c.value)} so far. Your recent monthly average is LKR ${formatCents(average)}.'));
    }
  }

  // Many small payments to one place add up.
  final month30 = since(30);
  final byShop = <String, List<Entry>>{};
  for (final e in spent) {
    if (e.note.isNotEmpty && e.date.compareTo(month30) >= 0) {
      byShop.putIfAbsent(e.note, () => []).add(e);
    }
  }
  for (final shop in byShop.entries.where((s) => s.value.length >= 4)) {
    final total = shop.value.fold<int>(0, (sum, e) => sum + e.amountCents);
    found.add(Insight('${shop.value.length} payments to ${shop.key}',
        'LKR ${formatCents(total)} in 30 days. Decide if you need all of them.'));
  }

  // The same amount to the same place in different months.
  final quarter = since(95);
  final repeats = <String, Set<String>>{};
  final sample = <String, Entry>{};
  for (final e in spent) {
    if (e.note.isEmpty || e.date.compareTo(quarter) < 0) continue;
    if (e.category == 'Rent' || e.category == 'Loan or lease payment') continue;
    final key = '${e.note}|${e.amountCents}';
    repeats.putIfAbsent(key, () => {}).add(e.date.substring(0, 7));
    sample[key] = e;
  }
  for (final r in repeats.entries.where((r) => r.value.length >= 2)) {
    final e = sample[r.key]!;
    found.add(Insight('Paid again and again: ${e.note}',
        'LKR ${formatCents(e.amountCents)} in ${r.value.length} months. Check that you still use it.'));
  }

  final charges = spent
      .where((e) => e.category == 'Bank charges and interest' && e.date.compareTo(quarter) >= 0)
      .fold<int>(0, (sum, e) => sum + e.amountCents);
  if (charges > 0) {
    found.add(Insight('Bank charges and interest',
        'LKR ${formatCents(charges)} in three months. This buys nothing. Pay cards in full where you can.'));
  }

  // Offers that name a place paid at least twice.
  final counts = <String, int>{};
  for (final e in spent) {
    if (e.note.isNotEmpty && e.date.compareTo(quarter) >= 0) {
      for (final word in e.note.toLowerCase().split(RegExp(r'[^a-z]+'))) {
        if (word.length >= 4 && !_common.contains(word)) {
          counts[word] = (counts[word] ?? 0) + 1;
        }
      }
    }
  }
  final used = <String>{};
  for (final offer in offers) {
    for (final word in offer.toLowerCase().split(RegExp(r'[^a-z]+'))) {
      if ((counts[word] ?? 0) >= 2 && used.add(word)) {
        found.add(Insight('Offer for a place you use: $word',
            '${offer.length > 200 ? '${offer.substring(0, 200)}…' : offer}\nCheck the conditions before you spend.'));
        break;
      }
    }
  }
  return found;
}
