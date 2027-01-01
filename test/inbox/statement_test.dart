import 'package:finance_app/records/models/entry.dart';
import 'package:finance_app/records/matching/matching.dart';
import 'package:finance_app/inbox/statements/statements.dart';
import 'package:flutter_test/flutter_test.dart';

// All names, numbers and amounts below are made up.
const sampath = '''
SAMPATH CREDIT CARD
1234 5/01/2030 900.00 25/01/2030 100.00
02/01/30 01/01/30 TEST FOOD CITY 500.00
03/01/30 03/01/30 TEST SHOP 200.00
04/01/30 03/01/30 TEST SHOP 200.00 CR
05/01/30 05/01/30 PAYMENT RECEIVED - CEFT 100.00 CR
06/01/30 06/01/30 INTEREST CHARGE 100.00
Page 1 of 1 400.00 800.00 300.00 900.00
''';

const combank = '''
COMBANK MAX LOYALTY
Statement 05/02/30
OPENING BALANCE 1,000.00
30/12 30/12 TEST PHARMACY 10/43/ 300.00
10/01 10/01 PAYMENT RECEIVED - THANK YOU 1,000.00 CR 1,000.00
300.00
50.00
25/02/30
''';

const hnb = '''
HATTON NATIONAL BANK
Card Number
Opening Balance 100.00
02/03/2030 01/03/2030 TEST CAFE 250.00
05/03/2030 04/03/2030 TEST FUEL
750.00
06/03/2030 06/03/2030 Payment 001 CR 100.00
28 Mar 2030 50.00 1,000.00
''';

const nationsTrust = '''
Consolidated Monthly Statement
Statement Period: 01-04-2030 to 30-04-2030
B/F 1,000.00
02-Apr 02-Apr CEFTS S111 500.00 1,500.00
03-Apr 03-Apr 9988776655 S112 500.00 1,000.00
09-Apr 09-Apr 9988776655 S113 200.00 800.00
30-Apr 30-Apr Int.Pd S114 10.00 810.00
''';

const frimi = '''
www.frimi.lk
B/F Balance 100.00
02-Apr-2030 02-Apr-2030 Schedule fund transfer to S201 40.00 0.00 60.00
Test Telecom
''';

Statement read(String text) => parseStatement(text)!;

List<String> states(ImportPlan plan) => [for (final l in plan.links) l.status];

Entry spent(String id, int cents, String date, [String note = '']) => Entry(
      id: id,
      isIncome: false,
      amountCents: cents,
      category: 'Food',
      date: date,
      note: note,
      updatedAt: 1,
    );

void main() {
  test('every layout adds up to its own totals', () {
    for (final text in [sampath, combank, hnb, nationsTrust, frimi]) {
      expect(read(text).balanced, true);
    }
    expect(read(sampath).lines.length, 5);
    expect(read(combank).lines.first.date, '2029-12-30');
    expect(read(hnb).lines[1].cents, 75000);
    expect(read(frimi).lines.single.description, 'Schedule fund transfer to Test Telecom');
    expect(parseStatement('some other file'), null);
  });

  test('a card statement records spending but not payments or refunds', () {
    final plan = planImport(read(sampath), [], []);
    expect(states(plan), ['added', 'cancelled', 'cancelled', 'transfer', 'added']);
    expect(plan.records.length, 2);
    expect(plan.records.last.category, 'Bank charges and interest');
  });

  test('importing the same statement again changes nothing', () {
    final first = planImport(read(sampath), [], []);
    final again = planImport(read(sampath), first.records, first.links);
    expect(again.records.length, 0);
    expect(again.links.length, 0);
    expect(again.alreadyKnown, 5);
  });

  test('a record the user already has is matched, not repeated', () {
    final plan =
        planImport(read(sampath), [spent('mine', 50000, '2030-01-02')], []);
    expect(plan.links.first.status, 'matched');
    expect(plan.links.first.entryId, 'mine');
    expect(plan.records.length, 1);
  });

  test('two possible records with different notes are asked about', () {
    final plan = planImport(read(sampath), [
      spent('a', 50000, '2030-01-01', 'lunch'),
      spent('b', 50000, '2030-01-01', 'gift'),
    ], []);
    expect(plan.links.first.status, 'ask');
  });

  test('unclear bank lines are asked, then the answer is remembered', () {
    final first = planImport(read(nationsTrust), [], []);
    expect(states(first), ['ask', 'ask', 'ask', 'added']);
    final answered = first.links[1];
    final record = answered.toEntry(category: 'Rent');
    final next = parseStatement(nationsTrust
        .replaceAll('2030', '2031'))!;
    final plan = planImport(
        next, [record], [answered.change('added', answered.id)]);
    expect(states(plan), ['ask', 'added', 'added', 'added']);
    expect(plan.records.first.category, 'Rent');
  });

  test('card repayment statement links reconcile in either import order by exact reference', () {
    final card = Statement(
      'Synthetic card', true,
      [StatementLine('2030-01-02', 'Payment received', 10000, true, 'SYN-REF-55')],
      50000, 40000,
    );
    final bank = Statement(
      'Synthetic bank', false,
      [StatementLine('2030-01-03', 'Credit card payment', 10000, false, 'SYN-REF-55')],
      200000, 190000,
    );

    final cardFirst = planImport(card, [], []);
    expect(states(cardFirst), ['transfer']);
    final bankSecond = planImport(bank, [
      spent('synthetic-existing-expense', 10000, '2030-01-03', 'Unrelated purchase'),
    ], cardFirst.links);
    expect(states(bankSecond), ['transfer']);
    expect(bankSecond.records, isEmpty);

    final bankFirst = planImport(bank, [], []);
    expect(states(bankFirst), ['ask']);
    final cardSecond = planImport(card, [], bankFirst.links);
    expect(states(cardSecond), ['transfer']);
    expect(cardSecond.updates.single.status, 'transfer');
  });

  test('statement repayment matching does not pair on amount and date alone', () {
    final card = Statement(
      'Synthetic card', true,
      [StatementLine('2030-01-02', 'Payment received', 10000, true)],
      50000, 40000,
    );
    final bank = Statement(
      'Synthetic bank', false,
      [StatementLine('2030-01-03', 'Credit card payment', 10000, false)],
      200000, 190000,
    );
    final cardFirst = planImport(card, [], []);
    final bankSecond = planImport(bank, [], cardFirst.links);
    expect(states(bankSecond), ['ask']);
    final bankFirst = planImport(bank, [], []);
    final cardSecond = planImport(card, [], bankFirst.links);
    expect(cardSecond.updates, isEmpty);
  });

  test('nothing is recorded when the totals do not add up', () {
    final broken = read(sampath.replaceFirst('500.00', '501.00'));
    expect(broken.balanced, false);
    final plan = planImport(broken, [], []);
    expect(plan.records.length, 0);
    expect(states(plan).toSet().single, 'ask');
  });
}
