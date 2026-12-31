import 'package:finance_app/email.dart';
import 'package:finance_app/email_templates.dart';
import 'package:flutter_test/flutter_test.dart';

EmailTemplateMatch? parse(String sender, String text, {String subject = 'Financial notice'}) =>
    analyzeEmailTemplate(
      sender: sender, subject: subject, text: text,
      sourceId: 'synthetic-message-001', verified: true,
    );

void main() {
  test('iPay parses day-month-year transaction dates and transfer direction', () {
    final result = parse('noreply@ipayglobal.ai',
      'Rs. 30,000.00 | Transaction Date | 06-12-2026 13:25:41 '
      '| Transaction ID | 2026120607554000002 | Type | Fund Transfer '
      '| To | Sample Person | Remarks | N/A | Status | SUCCESS')!;
    expect(result.templateId, 'ipay_transaction_summary_v1');
    expect(result.receipt!.amountCents, 3000000);
    expect(result.receipt!.date, DateTime(2026, 12, 6));
    expect(result.receipt!.kind, ReceiptKind.transfer);
    expect(result.receipt!.moneyIn, isFalse);
  });

  test('iPay supports ISO dates and treats a bank payee as ambiguous bank payment', () {
    final result = parse('noreply@ipayglobal.ai',
      'Rs. 5,550.00 | Transaction Date | 2026-11-24 14:09:41 '
      '| Transaction ID | 105730280 | Type | Utility Bill Payment '
      '| To | Sampath Bank | Remarks | N/A | Status | SUCCESS')!;
    expect(result.receipt!.date, DateTime(2026, 11, 24));
    expect(result.receipt!.kind, ReceiptKind.bankPayment);
  });

  test('iPay does not create a receipt for failed or undated transactions', () {
    expect(parse('noreply@ipayglobal.ai',
      'Rs. 100.00 Transaction Date 2026-12-01 Transaction ID 123456 Type Utility Bill Payment To CEB Remarks N/A Status FAILED'), isNull);
    expect(parse('noreply@ipayglobal.ai',
      'Rs. 100.00 Transaction ID 123456 Type Utility Bill Payment To CEB Remarks N/A Status SUCCESS'), isNull);
  });

  test('Keells uses net total and bill date, not item lines or gross total', () {
    final result = parse('web.jms@keells.com',
      'Bill Date | 22-Nov-2026 | Billed Time | 16:36:06 '
      '| Billed Store | Keells - Sample Store | Store Address | [redacted] '
      '| Bill No | 4046467 | Nexus No | xxxx6014 | Total Gross Amount | 4200.00 '
      '| Total Net Amount | 4194.00 | Credit Card | 4194.00')!;
    expect(result.receipt!.amountCents, 419400);
    expect(result.receipt!.date, DateTime(2026, 11, 22));
    expect(result.receipt!.category, 'Groceries');
    expect(result.receipt!.shop, 'Keells - Sample Store');
    expect(result.paymentMethod, 'Credit Card');
  });

  test('NWSDB payment confirmation extracts amount, date and reference', () {
    final result = parse('noreply@waterboard.lk',
      'Amount Paid | LKR 1153.40 | Account Number | account ****8715 '
      '| Transaction ID | 626203247327 | Payment Method | VISA xxxx6166 '
      '| Date | September 19, 2026 9:03 AM')!;
    expect(result.receipt!.amountCents, 115340);
    expect(result.receipt!.date, DateTime(2026, 9, 19));
    expect(result.receipt!.category, 'Utilities');
    expect(result.reference, '626203247327');
    expect(result.paymentMethod, 'VISA xxxx6166');
  });

  test('NWSDB bill notice extracts due date but never creates an expense', () {
    final result = parse('noreply@waterboard.lk',
      'Amount Due | Rs. 891.10 | Account Number | account ****8715 '
      '| Bill Reference | December 2026 | Service Address | Address redacted '
      '| Due Date | 05 January 2027')!;
    expect(result.kind, EmailDocumentKind.billNotice);
    expect(result.amountCents, 89110);
    expect(result.dueDate, DateTime(2027, 1, 5));
    expect(result.receipt, isNull);
  });

  test('EDL separates current monthly charge from total due', () {
    final result = parse('ebill@edl.lk',
      'Monthly Electricity Statement - DECEMBER 2026 '
      '| Account Number | account ****0707 | Reading Date | 2026-December-11 '
      '| Monthly Bill | Rs. 1,579.49 | Total Due | Rs. 1,966.25')!;
    expect(result.kind, EmailDocumentKind.billNotice);
    expect(result.amountCents, 157949);
    expect(result.secondaryAmountCents, 196625);
    expect(result.dueDate, isNull);
    expect(result.receipt, isNull);
  });

  test('CEB e-bill separates monthly charge from bill balance and parses reading date', () {
    final result = parse(
      'ebill@ceb.lk',
      'BILL-453-3822010707-20260516133816 '
      'Monthly Electricity Statement - MAY 2026 '
      'Account Number | account ****0707 | Reading Date | 2026-May-16 '
      '| Monthly Bill | Rs. 526.15 | Total Due | Rs. 317.87',
    )!;
    expect(result.kind, EmailDocumentKind.billNotice);
    expect(result.amountCents, 52615);
    expect(result.amountLabel, 'Current monthly charge');
    expect(result.secondaryAmountCents, 31787);
    expect(result.secondaryAmountLabel, 'Total due');
    expect(result.date, DateTime(2026, 5, 16));
    expect(result.dateLabel, 'Reading date');
    expect(result.dueDate, isNull);
    expect(result.receipt, isNull);
  });

  test('CEB gateway acknowledgement is pending settlement, not final paid', () {
    final result = parse('noreply-pay@ceb.lk',
      'Acknowledgement of Payment Reference Number 2117209505 '
      'Amount Paid to CEB 1537.85 LKR Charged Convenience Fee 0.00 LKR '
      'Total Amount 1537.85 LKR Date of Payment 2026-09-19 08:52:22 '
      'Payment Order ID 35875998. Bill settlement is successful only after bank cash transaction completes.')!;
    expect(result.receipt!.amountCents, 153785);
    expect(result.receipt!.date, DateTime(2026, 9, 19));
    expect(result.receipt!.kind, ReceiptKind.pendingPayment);
    expect(result.status, 'BANK_CONFIRMED_SETTLEMENT_PENDING');
  });

  test('ComBank credit-card payment is a liability repayment, not an expense', () {
    final result = parse('commercial_bk@combank.net',
      'Own Credit Card Payment in the amount of LKR 15849.30 '
      'from account ****8506 was received on 10/07/2026 via ComBank Digital.')!;
    expect(result.receipt!.amountCents, 1584930);
    expect(result.receipt!.date, DateTime(2026, 7, 10));
    expect(result.receipt!.kind, ReceiptKind.cardRepayment);
  });

  test('ComBank other-bank transfer remains a transfer', () {
    final result = parse('commercial_bk@combank.net',
      'Transfer to Other Banks in the amount of LKR 50000.00 '
      'from account ****8506 was received on 10/07/2026 via ComBank Digital.')!;
    expect(result.receipt!.kind, ReceiptKind.transfer);
  });

  test('Q+ declined payment is informational and never a transaction', () {
    final result = parse('combankqplus@combank.net',
      'Your Q+ Payment for LKR 6000.00 has been declined. CEB Account No - ****6104')!;
    expect(result.kind, EmailDocumentKind.failedPayment);
    expect(result.amountCents, 600000);
    expect(result.receipt, isNull);
  });

  test('CSE dividend entitlement is not recorded as received income', () {
    final result = parse('cdswarrantdetails@cse.lk',
      'Issuer Name : SAMPLE PLC Security Code : SAMP.N0000 '
      'Dividend/Coupon Payment : SECOND INTERIM DIVIDEND OF RS. 1.00 PER SHARE '
      'Record Date : 2026/10/12')!;
    expect(result.kind, EmailDocumentKind.dividendEntitlement);
    expect(result.merchant, 'SAMPLE PLC');
    expect(result.reference, 'SAMP.N0000');
    expect(result.amountCents, 100);
    expect(result.date, DateTime(2026, 10, 12));
    expect(result.receipt, isNull);
  });

  test('Ceylinco dividend warrant notice extracts paid date but not PDF amount', () {
    final result = parse(
      'noreply@ceyins.lk',
      'Please find attached dividend warrant in respect of final dividend paid on 27.05.2025',
      subject: 'DIVIDEND WARRANT - CEYLINCO HOLDINGS PLC',
    )!;
    expect(result.kind, EmailDocumentKind.paymentConfirmation);
    expect(result.date, DateTime(2025, 5, 27));
    expect(result.dateLabel, 'Payment date');
    expect(result.merchant, 'CEYLINCO HOLDINGS PLC');
    expect(result.amountCents, isNull);
    expect(result.receipt, isNull);
  });

  test('statement notice is recognised without parsing attachment as a transaction', () {
    final result = parse('hnbcardstatement@hnb.lk',
      'The detailed credit card e-statement is attached. [password instructions removed]',
      subject: 'HNB Credit Card E-Statement')!;
    expect(result.kind, EmailDocumentKind.statementNotice);
    expect(result.receipt, isNull);
  });

  test('revenue licence receipt extracts amount, date and reference', () {
    final result = parse('noreply@erl2.gov.lk',
      'Reference Number: ERLISP000002303923 Vehicle Number: [redacted] '
      'Amount(LKR): 1040.00 Transaction Date: 2026-07-06')!;
    expect(result.receipt!.amountCents, 104000);
    expect(result.receipt!.date, DateTime(2026, 7, 6));
    expect(result.reference, 'ERLISP000002303923');
    expect(result.receipt!.category, 'Vehicle expenses');
  });

  test('redacts account identifiers, personal details and password instructions', () {
    final safe = redactSensitiveEmailIdentifiers(
      'Dear Sample Person, | Account Number | 10/43/388/587/15 '
      '| User Name | Sample Person | User Location | 12 Sample Road '
      '| Service Address | 12 Sample Road | Password | 12345678',
    );
    expect(safe, isNot(contains('10/43/388/587/15')));
    expect(safe, isNot(contains('Sample Person')));
    expect(safe, isNot(contains('12 Sample Road')));
    expect(safe, isNot(contains('12345678')));
    expect(isSafeReceiptEmailText(safe), isTrue);
  });

  test('preserves transaction references while masking real card numbers', () {
    const reference = '2026120607554000002';
    const card = '4111111111111111';
    final safe = redactSensitiveEmailIdentifiers(
      'Transaction ID ${reference} Card Number ${card}',
    );
    expect(safe, contains(reference));
    expect(safe, isNot(contains(card)));
    expect(safe, contains('CARD ****1111'));
    expect(isSafeReceiptEmailText(safe), isTrue);
  });

  test('redacts account identifiers embedded in utility bill subjects', () {
    final ceb = redactSensitiveEmailSubject('ebill@ceb.lk', 'CEB e-Bill - 3822010707');
    final water = redactSensitiveEmailSubject('noreply@waterboard.lk', 'NWSDB e-Bill - 10/43/388/587/15');
    expect(ceb, isNot(contains('3822010707')));
    expect(water, isNot(contains('10/43/388/587/15')));
  });

  test('known financial sender registry is limited to observed addresses', () {
    expect(isKnownFinancialEmailSender('WEB.JMS@KEELLS.COM'), isTrue);
    expect(isKnownFinancialEmailSender('ebill@ceb.lk'), isTrue);
    expect(isKnownFinancialEmailSender('noreply@ceyins.lk'), isTrue);
    expect(isKnownFinancialEmailSender('cdse-warrants@cse.lk'), isTrue);
    expect(isKnownFinancialEmailSender('dbauto.email21@db.com'), isTrue);
    expect(isKnownFinancialEmailSender('unknown@example.com'), isFalse);
  });
}
