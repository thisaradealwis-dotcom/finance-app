import '../../core/app_files.dart';

/// The cards Home can show. The user picks which, and in what order.
enum HomeCard {
  tax('Tax year', 'Income and spending for your tax return', true),
  month('Month overview', 'Income minus expenses for one month', true),
  dues('Bills due', 'Unpaid bills, nearest first', true),
  unmatched('Bills to match', 'Expenses with no bill photo or reason', true),
  bring('Bring in payments', 'SMS, bank statement and email', true),
  debts('Cards and loans', 'What you owe and the payoff plan', false),
  goals('Freedom goals', 'Emergency fund and independence target', false),
  tips('Things to check', 'Spending that may be unnecessary', false),
  offers('Offers', 'Saved promotions from SMS and email', false),
  backup('Backup', 'When your records were last saved', false),
  recent('Recent transactions', 'The latest records of the month', true);

  const HomeCard(this.title, this.detail, this.onByDefault);
  final String title;
  final String detail;
  final bool onByDefault;
}

class HomeLayout {
  HomeLayout(this.order, this.shown);

  /// Every card once, in the user's order.
  final List<HomeCard> order;
  final Set<HomeCard> shown;

  List<HomeCard> get visible => [for (final c in order) if (shown.contains(c)) c];

  factory HomeLayout.standard() => HomeLayout(
      [...HomeCard.values], {for (final c in HomeCard.values) if (c.onByDefault) c});

  /// Unknown names are dropped. A card added by a later version of the app is
  /// put at the end with its usual setting.
  factory HomeLayout.fromJson(Map<String, Object?> json) {
    final byName = {for (final c in HomeCard.values) c.name: c};
    List<HomeCard> read(String key) => [
          for (final name in (json[key] is List ? json[key] as List : const []))
            if (byName[name] != null) byName[name]!
        ];
    final order = <HomeCard>{...read('order')}.toList();
    if (order.isEmpty) return HomeLayout.standard();
    final shown = read('shown').toSet();
    for (final c in HomeCard.values) {
      if (order.contains(c)) continue;
      order.add(c);
      if (c.onByDefault) shown.add(c);
    }
    return HomeLayout(order, shown);
  }

  Map<String, Object?> toJson() => {
        'order': [for (final c in order) c.name],
        'shown': [for (final c in visible) c.name],
      };

  static Future<HomeLayout> load() async => HomeLayout.fromJson(await readAppJson(homeCardsFile));

  Future<void> save() => writeAppJson(homeCardsFile, toJson());
}
