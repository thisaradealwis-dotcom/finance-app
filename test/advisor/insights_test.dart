import 'package:finance_app/records/models/entry.dart';
import 'package:finance_app/advisor/insights/insights.dart';
import 'package:flutter_test/flutter_test.dart';

var _n = 0;
Entry spend(String date, int rupees, {String note = '', String category = 'Food'}) => Entry(
    id: '${_n++}',
    isIncome: false,
    amountCents: rupees * 100,
    category: category,
    date: date,
    note: note,
    updatedAt: 1);

void main() {
  final now = DateTime(2026, 6, 20);
  List<String> titles(List<Entry> records, [List<String> offers = const []]) =>
      [for (final i in insights(records, offers, now)) i.title];

  test('says nothing about ordinary spending', () {
    expect(titles([spend('2026-06-01', 500)]), isEmpty);
  });

  test('finds a category above its recent average', () {
    expect(
        titles([
          spend('2026-04-05', 5000),
          spend('2026-05-05', 5000),
          spend('2026-06-05', 9000),
        ]),
        contains('Food is higher this month'));
  });

  test('finds repeated payments and monthly ones', () {
    final found = titles([
      for (var day = 1; day <= 4; day++) spend('2026-06-0$day', 300, note: 'Cafe'),
      spend('2026-05-02', 1200, note: 'Streamco', category: 'Entertainment'),
      spend('2026-06-02', 1200, note: 'Streamco', category: 'Entertainment'),
    ]);
    expect(found, contains('4 payments to Cafe'));
    expect(found, contains('Paid again and again: Streamco'));
  });

  test('shows an offer only for a place already used', () {
    final records = [
      spend('2026-05-02', 4000, note: 'KEELLS SUPER'),
      spend('2026-06-02', 3000, note: 'KEELLS SUPER'),
    ];
    expect(titles(records, ['20% off at Keells with your card']),
        contains('Offer for a place you use: keells'));
    expect(titles(records, ['20% off at Somewhere Else']), isEmpty);
  });
}
