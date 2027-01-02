import 'package:finance_app/inbox/email_import/email_file.dart';
import 'package:finance_app/inbox/email_import/email_rules.dart';
import 'package:flutter_test/flutter_test.dart';

// Every value here is made up.
EmailMessage mail(String text, {String id = 'm1', String from = 'bills@shop.example', String kind = 'new'}) =>
    EmailMessage(
        id: id, kind: kind, from: from, subject: 'Receipt', date: '2026-03-06', text: text, verified: true);

EmailFile fileOf(List<EmailMessage> messages) =>
    EmailFile(created: '', receipts: [], offers: [], unread: {}, messages: messages);

void main() {
  const rule = SenderRule(amountLabel: 'Total paid', dateLabel: 'Paid on', shop: 'Shop');

  test('reads the amount and date after the chosen words', () {
    final r = applyRule(rule, mail('Total paid: LKR 1,234.50\nPaid on 5 March 2026'))!;
    expect(r.amountCents, 123450);
    expect(r.toEntry().date, '2026-03-05');
    expect(r.id, 'email-msg-m1');
    expect(r.toEntry().isIncome, isFalse);
  });

  test('never guesses', () {
    expect(applyRule(rule, mail('Total paid 5.00 ... Total paid 6.00 Paid on 2026-03-05')), isNull);
    expect(applyRule(rule, mail('Amount 5.00 Paid on 2026-03-05')), isNull);
    expect(applyRule(rule, mail('Total paid 5.00 Paid on soon')), isNull);
    expect(applyRule(rule, mail('Total paid 5.00 Paid on 31/02/2026')), isNull);
    expect(applyRule(const SenderRule(amountLabel: ''), mail('5.00')), isNull);
  });

  test('a bank sender with no rule is offered one, and its records are marked', () {
    final file = fileOf([mail('Total paid 5.00 Paid on 2026-03-05', kind: 'bank')]);
    expect(sortEmail(file, SenderChoices()).noRule, {'bills@shop.example': 1});
    final ruled = SenderChoices(rules: {'bills@shop.example': rule});
    expect(sortEmail(file, ruled).receipts.single.fromBank, isTrue);
  });

  test('new senders wait until approved, rejected ones vanish', () {
    final file = fileOf([mail('Total paid 5.00 Paid on 2026-03-05')]);
    expect(sortEmail(file, SenderChoices()).waiting, {'bills@shop.example': 1});
    final yes = SenderChoices(status: {'bills@shop.example': approved});
    expect(sortEmail(file, yes).manual, hasLength(1));
    yes.rules['bills@shop.example'] = rule;
    expect(sortEmail(file, yes).receipts.single.receipt.amountCents, 500);
    yes.status['bills@shop.example'] = rejected;
    final gone = sortEmail(file, yes);
    expect([gone.receipts.length, gone.manual.length, gone.waiting.length], [0, 0, 0]);
  });

  test('choices survive being saved', () {
    final choices = SenderChoices(status: {'a@b.example': approved}, rules: {'a@b.example': rule});
    final back = SenderChoices.decode(choices.encode());
    expect(back.status, choices.status);
    expect(back.rules['a@b.example']!.toJson(), rule.toJson());
  });
}
