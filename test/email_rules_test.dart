import 'package:finance_app/email.dart';
import 'package:finance_app/email_file.dart';
import 'package:finance_app/email_rules.dart';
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

  test('reads the transaction date from the email subject when needed', () {
    final message = EmailMessage(
      id: 'subject-date',
      kind: 'new',
      from: 'bills@shop.example',
      subject: 'Paid on 05/03/2026',
      date: '2026-03-06',
      text: 'Total paid LKR 1,234.00',
      verified: true,
    );
    final receipt = applyRule(rule, message)!;
    expect(receipt.toEntry().date, '2026-03-05');
  });

  test('does not substitute email received date when transaction date is missing', () {
    const noDateRule = SenderRule(amountLabel: 'Total paid');
    expect(
      applyRule(noDateRule, mail('Total paid LKR 1,234.00')),
      isNull,
    );
  });

  test('reads Sri Lankan day-month-year dates without swapping day and month', () {
    final r = applyRule(
      rule,
      mail('Total paid LKR 1,234.00 Paid on 05/03/2026'),
    )!;
    expect(r.toEntry().date, '2026-03-05');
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

  test('known receipt sender with an unreadable date goes to manual review', () {
    final message = mail(
      'PickMe receipt Trip ID - 1234567890. Paid Amount LKR 250.00',
      from: pickMeSender,
      kind: 'receipt',
    );
    final sorted = sortEmail(fileOf([message]), SenderChoices());
    expect(sorted.manual, hasLength(1));
    expect(sorted.waiting, isEmpty);
  });


  test('approved custom rules can extend a known sender when its template changes', () {
    const sender = 'web.jms@keells.com';
    const custom = SenderRule(
      amountLabel: 'Amount to settle',
      dateLabel: 'Paid on',
      shop: 'Keells',
    );
    final message = mail(
      'Amount to settle LKR 1,250.00 Paid on 5 March 2026',
      from: sender,
      kind: 'finance',
    );
    final sorted = sortEmail(
      fileOf([message]),
      SenderChoices(status: {sender: approved}, rules: {sender: custom}),
    );
    expect(sorted.receipts, hasLength(1));
    expect(sorted.receipts.single.receipt.amountCents, 125000);
    expect(sorted.manual, isEmpty);
    expect(sorted.waiting, isEmpty);
  });

  test('unverified senders cannot use automatic reading rules', () {
    final unverified = EmailMessage(
      id: 'm2',
      kind: 'new',
      from: 'bills@shop.example',
      subject: 'Receipt',
      date: '2026-03-06',
      text: 'Total paid 5.00 Paid on 2026-03-05',
      verified: false,
    );
    expect(applyRule(rule, unverified), isNull);
    final sorted = sortEmail(
      fileOf([unverified]),
      SenderChoices(status: {'bills@shop.example': approved}, rules: {'bills@shop.example': rule}),
    );
    expect(sorted.receipts, isEmpty);
    expect(sorted.manual, hasLength(1));
  });

  test('money received rules create income entries', () {
    const incomeRule = SenderRule(
      amountLabel: 'Amount received',
      dateLabel: 'Received on',
      moneyIn: true,
      shop: 'Employer',
    );
    final receipt = applyRule(
      incomeRule,
      mail('Amount received LKR 50,000.00 Received on 2026-03-05'),
    )!;
    expect(receipt.moneyIn, isTrue);
    expect(receipt.toEntry().isIncome, isTrue);
  });

  test('unknown bank senders wait for approval', () {
    final bank = mail('Your statement is ready', kind: 'bank', from: 'bank@example.test');
    expect(sortEmail(fileOf([bank]), SenderChoices()).waiting, {'bank@example.test': 1});
  });

  test('bank card and loan repayments are classified and not treated as expenses', () {
    final card = applyRule(rule, mail(
      'Total paid: LKR 1,000.00\nPaid on 5 March 2026\nCredit card payment received',
    ))!;
    expect(card.kind, ReceiptKind.cardRepayment);
    expect(card.category, 'Card repayment');
    final loan = applyRule(rule, mail(
      'Total paid: LKR 12,500.00\nPaid on 5 March 2026\nMonthly loan instalment received',
    ))!;
    expect(loan.kind, ReceiptKind.loanRepayment);
    expect(loan.category, 'Loan or lease payment');
  });

  test('choices survive being saved', () {
    final choices = SenderChoices(status: {'a@b.example': approved}, rules: {'a@b.example': rule});
    final back = SenderChoices.decode(choices.encode());
    expect(back.status, choices.status);
    expect(back.rules['a@b.example']!.toJson(), rule.toJson());
  });
}
