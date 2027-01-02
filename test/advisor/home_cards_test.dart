import 'package:finance_app/advisor/home_cards/home_cards.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tax comes first in the standard layout', () {
    expect(HomeLayout.standard().visible.first, HomeCard.tax);
  });

  test('keeps the order and ticks the user chose', () {
    final layout = HomeLayout.standard();
    layout.order
      ..remove(HomeCard.offers)
      ..insert(0, HomeCard.offers);
    layout.shown
      ..add(HomeCard.offers)
      ..remove(HomeCard.tax);
    final again = HomeLayout.fromJson(layout.toJson());
    expect(again.order, layout.order);
    expect(again.visible, layout.visible);
    expect(again.visible.first, HomeCard.offers);
  });

  test('damaged or older settings still show every card once', () {
    expect(HomeLayout.fromJson({'order': 'x'}).order, HomeCard.values);
    final old = HomeLayout.fromJson({'order': ['month', 'month', 'gone'], 'shown': []});
    expect(old.order.toSet(), HomeCard.values.toSet());
    expect(old.order.length, HomeCard.values.length);
    expect(old.shown.contains(HomeCard.month), isFalse);
    expect(old.shown.contains(HomeCard.tax), isTrue);
  });
}
