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

  test('nothing is recorded when the totals do not add up', () {
    final broken = read(sampath.replaceFirst('500.00', '501.00'));
    expect(broken.balanced, false);
    final plan = planImport(broken, [], []);
    expect(plan.records.length, 0);
    expect(states(plan).toSet().single, 'ask');
  });
  test('card statement first: a clearly named bank repayment is paired as a transfer', () {
    final card = Statement('Sampath card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000);
    final cardFirst = planImport(card, [], []);
    expect(cardFirst.links.single.status, 'transfer');

    final bank = Statement('Bank account', false, [
      StatementLine('2030-01-10', 'SAMPATH CREDIT CARD BILL PAYMENT', 10000, false),
    ], 100000, 90000);
    final bankSecond = planImport(bank, [], cardFirst.links);
    expect(bankSecond.links.single.status, 'transfer');
    expect(bankSecond.updates.single.status, 'transfer');
  });

  test('bank statement first: imported expense is removed when uniquely identified card payment arrives', () {
    final bank = Statement('Bank account', false, [
      StatementLine('2030-01-10', 'SAMPATH CREDIT CARD BILL PAYMENT', 10000, false),
    ], 100000, 90000);
    final bankFirst = planImport(bank, [], []);
    expect(bankFirst.records.single.amountCents, 10000);
    expect(bankFirst.links.single.status, 'added');

    final card = Statement('Sampath card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000);
    final cardSecond = planImport(card, bankFirst.records, bankFirst.links);
    expect(cardSecond.records, isEmpty);
    expect(cardSecond.removedRecords.single.id, bankFirst.records.single.id);
    expect(cardSecond.updates.single.status, 'transfer');
    expect(cardSecond.updates.single.entryId, bankFirst.records.single.id);
    expect(cardSecond.links.single.status, 'transfer');
  });

  test('generic bill payment of same amount is not automatically removed', () {
    final bank = Statement('Bank account', false, [
      StatementLine('2030-01-10', 'BILL PAYMENT', 10000, false),
    ], 100000, 90000);
    final bankFirst = planImport(bank, [], []);
    final card = Statement('Sampath card', true, [
      StatementLine('2030-01-11', 'Payment Received', 10000, true),
    ], 50000, 40000);
    final cardSecond = planImport(card, bankFirst.records, bankFirst.links);
    expect(cardSecond.removedRecords, isEmpty);
    expect(cardSecond.updates, isEmpty);
    expect(cardSecond.links.single.status, 'transfer');
  });

  test('a user-edited bank expense is never changed automatically', () {
    final bank = Statement('Bank account', false, [
      StatementLine('2030-01-10', 'SAMPATH CREDIT CARD BILL PAYMENT', 10000, false),
    ], 100000, 90000);
    final bankFirst = planImport(bank, [], []);
    final original = bankFirst.records.single;
    final edited = Entry(
      id: original.id,
      isIncome: original.isIncome,
      amountCents: original.amountCents,
      category: 'Rent',
      date: original.date,
      note: original.note,
      updatedAt: original.updatedAt + 10,
    );
    final card = Statement('Sampath card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000);
    final cardSecond = planImport(card, [edited], bankFirst.links);
    expect(cardSecond.removedRecords, isEmpty);
    expect(cardSecond.links.single.status, 'transfer');
    expect(cardSecond.updates.single.status, 'ask',
        reason: 'An edited record is preserved and flagged for user review.');
    expect(cardSecond.updates.single.entryId, original.id);
  });

  test('card-first review cases cover Sampath, ComBank and HNB descriptions', () {
    final cases = [
      ('Sampath card', 'BILL PAYMENT', 'ask'),
      ('ComBank card', 'BILL PAYMENT COMMERCIAL BANK CREDIT CARD', 'transfer'),
      ('HNB card', 'BILLPAY HNB CARD', 'transfer'),
    ];
    for (final item in cases) {
      final cardFirst = planImport(Statement(item.$1, true, [
        StatementLine('2030-01-10', 'Payment Received', 10000, true),
      ], 50000, 40000), [], []);
      expect(cardFirst.links.single.status, 'transfer', reason: item.$1);

      final bankSecond = planImport(Statement('Bank account', false, [
        StatementLine('2030-01-10', item.$2, 10000, false),
      ], 100000, 90000), [], cardFirst.links);
      expect(bankSecond.links.single.status, item.$3, reason: item.$1);
      expect(bankSecond.records, isEmpty, reason: item.$1);
      if (item.$3 == 'transfer') {
        expect(bankSecond.updates.single.status, 'transfer', reason: item.$1);
      }
    }
  });

  test('bank-first review cases cover Sampath, ComBank and HNB descriptions', () {
    final cases = [
      ('Sampath card', 'BILL PAYMENT', 'ask'),
      ('ComBank card', 'BILL PAYMENT COMMERCIAL BANK CREDIT CARD', 'added'),
      ('HNB card', 'BILLPAY HNB CARD', 'added'),
    ];
    for (final item in cases) {
      final bankFirst = planImport(Statement('Bank account', false, [
        StatementLine('2030-01-10', item.$2, 10000, false),
      ], 100000, 90000), [], []);
      // An unqualified bill payment is ambiguous; an explicit card payment
      // may be imported provisionally and corrected only on a unique match.
      expect(bankFirst.links.single.status, item.$3, reason: item.$1);
      expect(bankFirst.records.length, item.$3 == 'added' ? 1 : 0,
          reason: item.$1);

      final cardSecond = planImport(Statement(item.$1, true, [
        StatementLine('2030-01-10', 'Payment Received', 10000, true),
      ], 50000, 40000), bankFirst.records, bankFirst.links);
      expect(cardSecond.links.single.status, 'transfer', reason: item.$1);
      if (item.$3 == 'added') {
        expect(cardSecond.updates.single.status, 'transfer', reason: item.$1);
        expect(cardSecond.removedRecords.single.id, bankFirst.records.single.id,
            reason: item.$1);
      } else {
        // BILL PAYMENT alone is ambiguous when imported before the card
        // statement. Keep it in the review queue; do not auto-correct it.
        expect(cardSecond.updates, isEmpty, reason: item.$1);
        expect(bankFirst.links.single.status, 'ask', reason: item.$1);
        expect(cardSecond.removedRecords, isEmpty, reason: item.$1);
        expect(bankFirst.records, isEmpty, reason: item.$1);
      }
    }
  });

  test('ambiguous bank payment remains a user question when card statement arrives later', () {
    final bankFirst = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-10', 'BILL PAYMENT', 10000, false),
    ], 100000, 90000), [], []);
    expect(bankFirst.links.single.status, 'ask');
    expect(bankFirst.records, isEmpty);

    final cardSecond = planImport(Statement('Sampath card', true, [
      StatementLine('2030-01-12', 'Payment Received', 10000, true),
    ], 50000, 40000), bankFirst.records, bankFirst.links);
    expect(cardSecond.links.single.status, 'transfer');
    expect(cardSecond.updates, isEmpty);
    expect(bankFirst.links.single.status, 'ask',
        reason: 'The ambiguous bank-side line remains in the review queue.');
    expect(cardSecond.removedRecords, isEmpty);
  });

  test('legacy imported ambiguous expense is preserved and changed to ask, not deleted', () {
    final legacy = Link(
      id: 'legacy-bank-bill',
      account: 'Bank account',
      date: '2030-01-10',
      description: 'BILL PAYMENT',
      cents: 10000,
      moneyIn: false,
      status: 'added',
      entryId: 'legacy-bank-bill',
      updatedAt: 100,
    );
    final expense = legacy.toEntry();
    final cardSecond = planImport(Statement('Sampath card', true, [
      StatementLine('2030-01-12', 'Payment Received', 10000, true),
    ], 50000, 40000), [expense], [legacy]);
    expect(cardSecond.removedRecords, isEmpty);
    expect(cardSecond.updates.single.status, 'ask');
    expect(cardSecond.updates.single.entryId, expense.id);
    expect(cardSecond.links.single.status, 'transfer');
  });

  test('BILLPAY is recognised as a payment marker but requires issuer identity', () {
    final cardFirst = planImport(Statement('HNB card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000), [], []);
    final clear = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-10', 'BILLPAY HNB CARD', 10000, false),
    ], 100000, 90000), [], cardFirst.links);
    expect(clear.links.single.status, 'transfer');

    final ambiguous = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-10', 'BILLPAY', 10000, false),
    ], 100000, 90000), [], cardFirst.links);
    expect(ambiguous.links.single.status, 'ask');
  });


  test('same-amount utility bill is not paired with a card repayment', () {
    final cardFirst = planImport(Statement('Sampath card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000), [], []);
    final bankSecond = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-10', 'SAMPATH WATER BILL PAYMENT', 10000, false),
    ], 100000, 90000), [], cardFirst.links);
    expect(bankSecond.links.single.status, 'added');
    expect(bankSecond.records.single.note, 'SAMPATH WATER BILL PAYMENT');
    expect(bankSecond.updates, isEmpty);
  });

  test('HNB truncated MB BillPmt narration pairs uniquely in both import orders', () {
    final card = Statement('HNB card', true, [
      StatementLine('2030-03-06', 'Payment 001', 10000, true),
    ], 50000, 40000);
    final bankLine = StatementLine(
        '2030-03-06', 'MB BillPmt/Credit Card P', 10000, false);

    // Card statement first: the unique truncated bill-payment narration is
    // enough contextual evidence to pair, without asking the user.
    final cardFirst = planImport(card, [], []);
    expect(cardFirst.links.single.status, 'transfer');
    final bankSecond = planImport(
        Statement('HNB account', false, [bankLine], 100000, 90000),
        [], cardFirst.links);
    expect(bankSecond.links.single.status, 'transfer');
    expect(bankSecond.records, isEmpty);
    expect(bankSecond.updates.single.status, 'transfer');

    // Bank statement first: keep it as a question until the HNB card line
    // supplies the unique matching context; then resolve the question.
    final bankFirst = planImport(
        Statement('HNB account', false, [bankLine], 100000, 90000),
        [], []);
    expect(bankFirst.links.single.status, 'ask');
    expect(bankFirst.records, isEmpty);
    final cardSecond = planImport(card, bankFirst.records, bankFirst.links);
    expect(cardSecond.links.single.status, 'transfer');
    expect(cardSecond.updates.single.status, 'transfer');
    expect(cardSecond.updates.single.entryId, isEmpty);
    expect(cardSecond.removedRecords, isEmpty);
    expect(cardSecond.records, isEmpty);
  });

  test('HNB truncated bill payment asks when more than one bank candidate exists', () {
    final cardFirst = planImport(Statement('HNB card', true, [
      StatementLine('2030-03-06', 'Payment 001', 10000, true),
    ], 50000, 40000), [], []);
    final bankSecond = planImport(Statement('HNB account', false, [
      StatementLine('2030-03-06', 'MB BillPmt/Credit Card P', 10000, false),
      StatementLine('2030-03-06', 'MB BillPmt/Credit Card P', 10000, false),
    ], 100000, 80000), [], cardFirst.links);
    expect(bankSecond.links.map((l) => l.status), everyElement('ask'));
    expect(bankSecond.records, isEmpty);
    expect(bankSecond.updates, isEmpty);
    expect(bankSecond.links.map((l) => l.status), everyElement('ask'));
  });

  test('Sampath CEFT and HNB iPay narration remain ambiguous in both import orders', () {
    final card = Statement('Sampath card', true, [
      StatementLine(
          '2030-04-05', 'PAYMENT RECEIVED - CEFT (LOLC)', 12000, true),
    ], 50000, 38000);
    final bankLine = StatementLine(
        '2030-04-05', 'JustPay/123456/IPAY_JP-2', 12000, false);

    final cardFirst = planImport(card, [], []);
    expect(cardFirst.links.single.status, 'transfer');
    final bankSecond = planImport(
        Statement('HNB account', false, [bankLine], 100000, 88000),
        [], cardFirst.links);
    expect(bankSecond.links.single.status, 'ask');
    expect(bankSecond.records, isEmpty);

    final bankFirst = planImport(
        Statement('HNB account', false, [bankLine], 100000, 88000),
        [], []);
    expect(bankFirst.links.single.status, 'ask');
    expect(bankFirst.records, isEmpty);
    final cardSecond = planImport(card, bankFirst.records, bankFirst.links);
    expect(cardSecond.links.single.status, 'transfer');
    expect(cardSecond.updates, isEmpty);
    expect(bankFirst.links.single.status, 'ask');
    expect(cardSecond.removedRecords, isEmpty);
  });

  test('ComBank Payment Received Thank You remains review-only without bank wording', () {
    final card = Statement('ComBank card', true, [
      StatementLine(
          '2030-05-10', 'PAYMENT RECEIVED - THANK YOU', 15000, true),
    ], 50000, 35000);
    final bankLine = StatementLine(
        '2030-05-10', 'UNRECOGNISED BANK NARRATION', 15000, false);

    final cardFirst = planImport(card, [], []);
    final bankSecond = planImport(
        Statement('Bank account', false, [bankLine], 100000, 85000),
        [], cardFirst.links);
    expect(bankSecond.links.single.status, 'ask');
    expect(bankSecond.records, isEmpty);

    final bankFirst = planImport(
        Statement('Bank account', false, [bankLine], 100000, 85000),
        [], []);
    expect(bankFirst.links.single.status, 'ask');
    final cardSecond = planImport(card, bankFirst.records, bankFirst.links);
    expect(cardSecond.updates, isEmpty);
    expect(bankFirst.links.single.status, 'ask');
    expect(cardSecond.removedRecords, isEmpty);
  });

  test('same-amount utility bill imported first is preserved when card statement arrives', () {
    final bankFirst = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-10', 'SAMPATH WATER BILL PAYMENT', 10000, false),
    ], 100000, 90000), [], []);
    expect(bankFirst.links.single.status, 'added');
    final cardSecond = planImport(Statement('Sampath card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000), bankFirst.records, bankFirst.links);
    expect(cardSecond.removedRecords, isEmpty);
    expect(cardSecond.updates, isEmpty);
    expect(cardSecond.links.single.status, 'transfer');
  });


  test('a card repayment cannot be paired with a second bank line in a later import', () {
    final cardFirst = planImport(Statement('Sampath card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000), [], []);

    final firstBank = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-10', 'SAMPATH CREDIT CARD BILL PAYMENT', 10000, false),
    ], 100000, 90000), [], cardFirst.links);
    expect(firstBank.links.single.status, 'transfer');
    expect(firstBank.updates.single.entryId, firstBank.links.single.id);

    final secondBank = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-11', 'SAMPATH CREDIT CARD BILL PAYMENT', 10000, false),
    ], 90000, 80000), [], [...cardFirst.links.map((l) =>
      firstBank.updates.single.id == l.id ? firstBank.updates.single : l)]);
    expect(secondBank.links.single.status, 'ask');
    expect(secondBank.records, isEmpty);
    expect(secondBank.updates, isEmpty);
  });

  test('a bank-first card repayment cannot be paired with a second bank line', () {
    final bankFirst = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-10', 'SAMPATH CREDIT CARD BILL PAYMENT', 10000, false),
    ], 100000, 90000), [], []);
    final cardSecond = planImport(Statement('Sampath card', true, [
      StatementLine('2030-01-10', 'Payment Received', 10000, true),
    ], 50000, 40000), bankFirst.records, bankFirst.links);
    expect(cardSecond.updates.single.status, 'transfer');
    expect(cardSecond.links.single.entryId, bankFirst.links.single.id);

    final secondBank = planImport(Statement('Bank account', false, [
      StatementLine('2030-01-11', 'SAMPATH CREDIT CARD BILL PAYMENT', 10000, false),
    ], 90000, 80000), bankFirst.records, [
      cardSecond.updates.single,
      cardSecond.links.single,
    ]);
    expect(secondBank.links.single.status, 'ask');
    expect(secondBank.records, isEmpty);
    expect(secondBank.updates, isEmpty);
  });

}
