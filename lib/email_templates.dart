import 'email.dart';

enum EmailDocumentKind { billNotice, failedPayment, statementNotice, dividendEntitlement, dividendWarrant, tradeConfirmation, subscriptionOrder, paymentConfirmation }

class EmailTemplateDefinition {
  const EmailTemplateDefinition(this.id, this.sender, this.name, this.description);
  final String id, sender, name, description;
}

/// Sender formats observed in this project's historical mailbox.
const observedEmailTemplates = <EmailTemplateDefinition>[
  EmailTemplateDefinition('pickme_trip_receipt_v1', 'support@pickme.lk', 'PickMe trip receipt', 'Paid fare, trip date, trip ID and payment method.'),
  EmailTemplateDefinition('ipay_transaction_summary_v1', 'noreply@ipayglobal.ai', 'iPay transaction summary', 'Amount, date, transaction ID, type, payee and status.'),
  EmailTemplateDefinition('keells_ebill_v1', 'web.jms@keells.com', 'Keells itemised e-bill', 'Bill date, store, bill number, item lines, net total and payment method.'),
  EmailTemplateDefinition('nwsdb_bill_v1', 'noreply@waterboard.lk', 'NWSDB water bill', 'Amount due and due date; not a payment receipt.'),
  EmailTemplateDefinition('nwsdb_payment_v1', 'noreply@waterboard.lk', 'NWSDB payment confirmation', 'Amount paid, transaction ID, method and date.'),
  EmailTemplateDefinition('edl_bill_v1', 'ebill@edl.lk', 'Electricity monthly e-bill', 'Monthly charge, total due and reading date.'),
  EmailTemplateDefinition('ceb_bill_v1', 'ebill@ceb.lk', 'CEB monthly e-bill', 'Monthly charge, total due and reading date.'),
  EmailTemplateDefinition('ceb_gateway_payment_v1', 'noreply-pay@ceb.lk', 'CEB payment acknowledgement', 'Amount, fee, total, reference and date; settlement caveat applies.'),
  EmailTemplateDefinition('combank_fund_transfer_v1', 'commercial_bk@combank.net', 'ComBank Digital transfer alert', 'Transfer type, amount and date.'),
  EmailTemplateDefinition('combank_qplus_declined_v1', 'combankqplus@combank.net', 'ComBank Q+ declined payment', 'Declined amount; not a completed transaction.'),
  EmailTemplateDefinition('combank_card_statement_v1', 'e-statement@combank.net', 'ComBank credit-card statement', 'Password-protected statement PDF.'),
  EmailTemplateDefinition('sampath_card_statement_v1', 'e-statements@sampath.lk', 'Sampath card statement', 'Password-protected statement PDF.'),
  EmailTemplateDefinition('hnb_card_statement_v1', 'hnbcardstatement@hnb.lk', 'HNB card statement', 'Password-protected statement PDF.'),
  EmailTemplateDefinition('hnb_account_statement_v1', 'e-statements@hnb.lk', 'HNB account statement', 'Password-protected account statement PDF.'),
  EmailTemplateDefinition('ntb_frimi_statement_v1', 'estatement@info.nationstrust.com', 'Nations Trust / FriMi statement', 'Statement or WHT certificate attachment.'),
  EmailTemplateDefinition('cds_statement_v1', 'cdsestatements@cse.lk', 'CDS portfolio statement', 'Password-protected investment statement PDF.'),
  EmailTemplateDefinition('cse_dividend_entitlement_v1', 'cdswarrantdetails@cse.lk', 'CDS dividend entitlement', 'Per-share dividend and record date; not proof of payment.'),
  EmailTemplateDefinition('cds_dividend_warrant_v1', 'cdse-warrants@cds.lk', 'CDS dividend e-warrant', 'Dividend warrant and tax-certificate attachments.'),
  EmailTemplateDefinition('cds_dividend_warrant_v1', 'cdse-warrants@cse.lk', 'CDS dividend e-warrant', 'Alternate sender for the same password-protected warrant format.'),
  EmailTemplateDefinition('nestor_trade_confirmation_v1', 'documentation@nestorstockbrokers.lk', 'Nestor trade confirmation', 'PDF trade date, settlement date, shares, fees and net settlement.'),
  EmailTemplateDefinition('deutsche_dividend_advice_v1', 'dbauto.email14@db.com', 'Dividend payment advice', 'PDF gross dividend, tax, net remittance and bank reference.'),
  EmailTemplateDefinition('deutsche_dividend_advice_v1', 'dbauto.email21@db.com', 'Dividend payment advice', 'Same Deutsche dividend advice format from the alternate sender.'),
  EmailTemplateDefinition('dialog_subscription_order_v1', 'no-reply-cmp@dialog.lk', 'Dialog subscription order', 'PDF amount payable and monthly rental; not proof of payment.'),
  EmailTemplateDefinition('ceylinco_dividend_warrant_v1', 'noreply@ceyins.lk', 'Ceylinco dividend warrant', 'Payment date in email; PDF contains shares, gross dividend, AIT and net dividend.'),
  EmailTemplateDefinition('revenue_licence_receipt_v1', 'noreply@erl2.gov.lk', 'Revenue licence receipt', 'Paid amount, transaction date and reference.'),
];

bool isKnownFinancialEmailSender(String sender) =>
    observedEmailTemplates.any((t) => t.sender == sender.trim().toLowerCase());

class EmailTemplateMatch {
  const EmailTemplateMatch({
    required this.templateId, required this.kind, required this.summary,
    this.receipt, this.amountCents, this.secondaryAmountCents, this.amountLabel = 'Amount',
    this.secondaryAmountLabel, this.date, this.dueDate, this.reference,
    this.paymentMethod, this.status, this.merchant, this.note,
  });
  final String templateId;
  final EmailDocumentKind kind;
  final String summary;
  final Receipt? receipt;
  final int? amountCents, secondaryAmountCents;
  final String amountLabel;
  final String? secondaryAmountLabel;
  final DateTime? date, dueDate;
  final String dateLabel;
  final String? reference, paymentMethod, status, merchant, note;
}

String _plain(String s) => s.replaceAll('*', ' ').replaceAll('|', ' | ').replaceAll(RegExp(r'\s+'), ' ').trim();

int? _money(String s) {
  final v = double.tryParse(s.replaceAll(',', '').trim());
  return v == null || !v.isFinite || v <= 0 ? null : (v * 100).round();
}

int? _amount(String body, String label) {
  final pattern = RegExp.escape(label) + r'\s*[:|\-]?\s*(?:LKR|Rs\.?)?\s*([\d,]+(?:\.\d{1,2})?)';
  final m = RegExp(pattern, caseSensitive: false).firstMatch(body);
  return m == null ? null : _money(m.group(1)!);
}

DateTime? _valid(int y, int m, int d) {
  final x = DateTime(y, m, d);
  return x.year != y || x.month != m || x.day != d || x.isAfter(DateTime.now().add(const Duration(days: 1))) ? null : x;
}

const _months = <String,int>{'jan':1,'january':1,'feb':2,'february':2,'mar':3,'march':3,'apr':4,'april':4,'may':5,'jun':6,'june':6,'jul':7,'july':7,'aug':8,'august':8,'sep':9,'sept':9,'september':9,'oct':10,'october':10,'nov':11,'november':11,'dec':12,'december':12};

DateTime? _dateValue(String s) {
  var m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(s.trim());
  if (m != null) return _valid(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  m = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})').firstMatch(s.trim());
  if (m != null) return _valid(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
  m = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})').firstMatch(s.trim());
  if (m != null) return _valid(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
  m = RegExp(r'^(\d{4})-([A-Za-z]{3,9})-(\d{1,2})').firstMatch(s.trim());
  if (m != null) {
    final month = _months[m[2]!.toLowerCase()];
    if (month != null) return _valid(int.parse(m[1]!), month, int.parse(m[3]!));
  }
  m = RegExp(r'^(\d{1,2})-([A-Za-z]{3,9})-(\d{4})').firstMatch(s.trim());
  if (m != null) {
    final month = _months[m[2]!.toLowerCase()];
    if (month != null) return _valid(int.parse(m[3]!), month, int.parse(m[1]!));
  }
  m = RegExp(r'^([A-Za-z]{3,9})\s+(\d{1,2}),?\s+(\d{4})').firstMatch(s.trim());
  if (m != null) {
    final month = _months[m[1]!.toLowerCase()];
    if (month != null) return _valid(int.parse(m[3]!), month, int.parse(m[2]!));
  }
  return null;
}

DateTime? _dateAfter(String body, String label) {
  final i = body.toLowerCase().indexOf(label.toLowerCase());
  if (i < 0) return null;
  return _dateValue(body.substring(i + label.length).replaceFirst(RegExp(r'^\s*[:|\-]?\s*'), ''));
}

String? _field(String body, String label) {
  const labels = [
    'Transaction ID', 'Type', 'To', 'Remarks', 'Status', 'Payment Method',
    'Date', 'Amount Paid', 'Account Number', 'Bill Reference', 'Service Address',
    'Due Date', 'Reference Number', 'Payment Order ID', 'Issuer Name',
    'Security Code', 'Dividend/Coupon Payment', 'Record Date', 'Bill No',
    'Billed Store', 'Store Address', 'Address', 'Bill Date', 'Billed Time',
    'Nexus No', 'Cashier ID', 'Store Mobile', 'Monthly Bill', 'Total Due', 'Total Net Amount',
    'Payment Type', 'Vehicle Number', 'User Name', 'User Location', 'Name', 'Personal detail', 'Bill settlement', 'Transaction Date',
  ];
  final next = labels.where((item) => item.toLowerCase() != label.toLowerCase())
      .map(RegExp.escape).join('|');
  final pattern = RegExp.escape(label) + r'\s*[:|\-]?\s*(.+?)(?=\s*\|\s*|\s+(?:' + next + r')\s*[:|\-]?|\s*$)';
  return RegExp(pattern, caseSensitive: false).firstMatch(body)?.group(1)?.trim();
}

Receipt _receipt(String id, int amount, DateTime date, String shop, String category,
        {ReceiptKind kind = ReceiptKind.spend, bool cash = false}) =>
    Receipt(id: id, amountCents: amount, date: date, shop: shop, category: category, kind: kind, cash: cash);

/// Parses only observed formats. Non-payment documents are surfaced as
/// notices, never silently converted into income or expense entries.
EmailTemplateMatch? analyzeEmailTemplate({
  required String sender, required String subject, required String text,
  required String sourceId, required bool verified,
}) {
  if (text.isEmpty || text.length > 100000 || sourceId.isEmpty) return null;
  final from = sender.trim().toLowerCase();
  final body = _plain(subject + ' ' + text);

  if (from == 'noreply@ipayglobal.ai') {
    final type = _field(body, 'Type'), payee = _field(body, 'To'), status = _field(body, 'Status');
    final m = RegExp(r'(?:LKR|Rs\.?)\s*([\d,]+(?:\.\d{1,2})?)\s*\|?\s*Transaction Date', caseSensitive: false).firstMatch(body);
    final amount = m == null ? null : _money(m.group(1)!);
    final date = _dateAfter(body, 'Transaction Date');
    if (type == null || payee == null || amount == null || date == null || status?.toUpperCase() != 'SUCCESS') return null;
    final transfer = type.toLowerCase() == 'fund transfer';
    final bank = RegExp(r'\b(bank|credit card|loan|lease)\b', caseSensitive: false).hasMatch(payee);
    final bankKind = classifyEmailReceiptKind(body, payee: payee);
    final kind = transfer ? ReceiptKind.transfer
        : bank ? (bankKind == ReceiptKind.spend ? ReceiptKind.bankPayment : bankKind)
        : ReceiptKind.spend;
    final category = kind == ReceiptKind.cardRepayment ? 'Card repayment'
        : kind == ReceiptKind.loanRepayment ? 'Loan or lease payment'
        : kind == ReceiptKind.bankPayment ? 'Bank payment'
        : RegExp(r'(mobile|broadband|fixedline|dialog|mobitel|hutch|airtel)', caseSensitive: false).hasMatch(payee) ? 'Phone and internet'
        : RegExp(r'(electricity|water|ceb|edl|nwsdb)', caseSensitive: false).hasMatch(payee) ? 'Utilities' : 'Other';
    final receipt = _receipt('email-ipay-' + sourceId, amount, date, 'iPay: ' + payee, category, kind: kind);
    return EmailTemplateMatch(
      templateId: 'ipay_transaction_summary_v1', kind: EmailDocumentKind.paymentConfirmation,
      summary: 'Successful iPay ' + type.toLowerCase() + ' · LKR ' + formatCents(amount) + ' · ' + formatDate(date) + ' · ' + payee,
      receipt: receipt, amountCents: amount, date: date, dateLabel: 'Transaction date', reference: _field(body, 'Transaction ID'),
      status: 'SUCCESS', merchant: payee, note: 'Transfers and bank destinations require direction confirmation.',
    );
  }

  if (from == 'web.jms@keells.com') {
    final amount = _amount(body, 'Total Net Amount'), date = _dateAfter(body, 'Bill Date');
    final bill = _field(body, 'Bill No'), store = _field(body, 'Billed Store');
    if (amount == null || date == null || bill == null || store == null) return null;
    final method = RegExp(r'\b(Credit Card|Debit Card|Cash)\b', caseSensitive: false).firstMatch(body)?.group(1);
    final receipt = _receipt('email-keells-' + bill.replaceAll(RegExp(r'\D'), ''), amount, date, store, 'Groceries', cash: method?.toLowerCase() == 'cash');
    return EmailTemplateMatch(
      templateId: 'keells_ebill_v1', kind: EmailDocumentKind.paymentConfirmation,
      summary: 'Keells purchase · LKR ' + formatCents(amount) + ' · ' + formatDate(date) + ' · ' + store,
      receipt: receipt, amountCents: amount, date: date, dateLabel: 'Bill date', reference: bill, paymentMethod: method, merchant: store,
    );
  }

  if (from == 'noreply@waterboard.lk') {
    if (body.toLowerCase().contains('amount paid')) {
      final amount = _amount(body, 'Amount Paid'), date = _dateAfter(body, 'Date'), ref = _field(body, 'Transaction ID');
      if (amount == null || date == null || ref == null) return null;
      final method = _field(body, 'Payment Method');
      final receipt = _receipt('email-nwsdb-' + ref.replaceAll(RegExp(r'\W'), ''), amount, date, 'National Water Supply & Drainage Board', 'Utilities');
      return EmailTemplateMatch(
        templateId: 'nwsdb_payment_v1', kind: EmailDocumentKind.paymentConfirmation,
        summary: 'Water bill paid · LKR ' + formatCents(amount) + ' · ' + formatDate(date),
        receipt: receipt, amountCents: amount, date: date, reference: ref, paymentMethod: method, status: 'SUCCESS',
      );
    }
    if (body.toLowerCase().contains('amount due')) {
      final amount = _amount(body, 'Amount Due'), due = _dateAfter(body, 'Due Date');
      return EmailTemplateMatch(
        templateId: 'nwsdb_bill_v1', kind: EmailDocumentKind.billNotice,
        summary: 'Water bill notice · ' + (amount == null ? 'amount unavailable' : 'LKR ' + formatCents(amount) + ' due') + (due == null ? '' : ' · due ' + formatDate(due)),
        amountCents: amount, amountLabel: 'Amount due', dueDate: due, reference: _field(body, 'Bill Reference'),
        merchant: 'National Water Supply & Drainage Board',
        note: 'A bill notice is not proof of payment and must not be recorded as an expense.',
      );
    }
  }

  if (from == 'ebill@edl.lk') {
    final monthly = _amount(body, 'Monthly Bill'), total = _amount(body, 'Total Due');
    if (monthly == null && total == null) return null;
    return EmailTemplateMatch(
      templateId: 'edl_bill_v1', kind: EmailDocumentKind.billNotice,
      summary: 'Electricity bill · current charge ' + (monthly == null ? 'unavailable' : 'LKR ' + formatCents(monthly)) + ' · total due ' + (total == null ? 'unavailable' : 'LKR ' + formatCents(total)),
      amountCents: monthly, amountLabel: 'Current monthly charge', secondaryAmountCents: total,
      secondaryAmountLabel: 'Total due', merchant: 'Electricity Distribution Lanka',
      date: _dateAfter(body, 'Reading Date'), dateLabel: 'Reading date',
      note: 'Monthly Bill is the current-period charge. Total Due is the bill balance and can differ because of previous balance or credits. No due date was present in the email body.',
    );
  }

  if (from == 'ebill@ceb.lk') {
    final monthly = _amount(body, 'Monthly Bill'), total = _amount(body, 'Total Due');
    if (monthly == null && total == null) return null;
    return EmailTemplateMatch(
      templateId: 'ceb_bill_v1', kind: EmailDocumentKind.billNotice,
      summary: 'CEB electricity bill · current charge ' + (monthly == null ? 'unavailable' : 'LKR ' + formatCents(monthly)) + ' · total due ' + (total == null ? 'unavailable' : 'LKR ' + formatCents(total)),
      amountCents: monthly, amountLabel: 'Current monthly charge',
      secondaryAmountCents: total, secondaryAmountLabel: 'Total due',
      date: _dateAfter(body, 'Reading Date'), dateLabel: 'Reading date',
      merchant: 'Ceylon Electricity Board',
      note: 'This is a bill notice, not proof of payment. The email body does not provide a reliable due date.',
    );
  }

  if (from == 'noreply-pay@ceb.lk') {
    final toCeb = _amount(body, 'Amount Paid to CEB'), total = _amount(body, 'Total Amount');
    final date = _dateAfter(body, 'Date of Payment');
    final ref = _field(body, 'Payment Order ID') ?? _field(body, 'Reference Number');
    if (toCeb == null || total == null || date == null || ref == null) return null;
    final receipt = _receipt('email-ceb-' + ref.replaceAll(RegExp(r'\W'), ''), total, date, 'Ceylon Electricity Board', 'Utilities', kind: ReceiptKind.pendingPayment);
    return EmailTemplateMatch(
      templateId: 'ceb_gateway_payment_v1', kind: EmailDocumentKind.paymentConfirmation,
      summary: 'CEB payment acknowledged · total LKR ' + formatCents(total) + ' · ' + formatDate(date),
      receipt: receipt, amountCents: total, amountLabel: 'Total amount (settlement pending)',
      secondaryAmountCents: toCeb, secondaryAmountLabel: 'Amount paid to CEB', date: date, dateLabel: 'Payment date', reference: ref,
      status: 'BANK_CONFIRMED_SETTLEMENT_PENDING',
      note: 'The email says bill settlement is successful only after the bank completes the cash transaction. Verify the final debit before saving.',
    );
  }

  if (from == 'commercial_bk@combank.net') {
    final m = RegExp(r'in the amount of LKR\s*([\d,]+(?:\.\d{1,2})?)', caseSensitive: false).firstMatch(body);
    final amount = m == null ? null : _money(m.group(1)!);
    final date = _dateAfter(body, 'was received on');
    if (amount != null && date != null) {
      final card = RegExp(r'own credit card payment', caseSensitive: false).hasMatch(body);
      final receipt = _receipt('email-combank-' + sourceId, amount, date,
        card ? 'Commercial Bank credit-card payment' : 'Commercial Bank transfer',
        card ? 'Card repayment' : 'Other', kind: card ? ReceiptKind.cardRepayment : ReceiptKind.transfer);
      return EmailTemplateMatch(
        templateId: 'combank_fund_transfer_v1', kind: EmailDocumentKind.paymentConfirmation,
        summary: (card ? 'Credit-card repayment' : 'Bank transfer') + ' · LKR ' + formatCents(amount) + ' · ' + formatDate(date),
        receipt: receipt, amountCents: amount, date: date, dateLabel: 'Transaction date', status: 'COMPLETED',
        note: 'The transfer alert does not identify the recipient. Confirm own-account transfers before classifying.',
      );
    }
    if (body.toLowerCase().contains('status - completed')) {
      return const EmailTemplateMatch(
        templateId: 'combank_bill_payment_v1', kind: EmailDocumentKind.paymentConfirmation,
        summary: 'ComBank bill-payment status · completed · amount not provided',
        status: 'COMPLETED', merchant: 'Water Supply & Drainage Board',
        note: 'Match this reference to a bank debit or bill record. Do not invent an amount or transaction date.',
      );
    }
  }

  if (from == 'noreply@erl2.gov.lk') {
    final amount = _amount(body, 'Amount(LKR)'), date = _dateAfter(body, 'Transaction Date'), ref = _field(body, 'Reference Number');
    if (amount != null && date != null && ref != null) {
      final receipt = _receipt('email-revenue-' + ref.replaceAll(RegExp(r'\W'), ''), amount, date, 'Motor traffic revenue licence', 'Vehicle expenses');
      return EmailTemplateMatch(
        templateId: 'revenue_licence_receipt_v1', kind: EmailDocumentKind.paymentConfirmation,
        summary: 'Revenue licence paid · LKR ' + formatCents(amount) + ' · ' + formatDate(date),
        receipt: receipt, amountCents: amount, date: date, dateLabel: 'Transaction date', reference: ref, status: 'ISSUED',
      );
    }
  }

  if (from == 'combankqplus@combank.net' &&
      RegExp(r'payment for LKR\s*[\d,]+(?:\.\d{1,2})?\s+has been declined', caseSensitive: false).hasMatch(body)) {
    final m = RegExp(r'payment for LKR\s*([\d,]+(?:\.\d{1,2})?)', caseSensitive: false).firstMatch(body);
    final amount = m == null ? null : _money(m.group(1)!);
    return EmailTemplateMatch(
      templateId: 'combank_qplus_declined_v1', kind: EmailDocumentKind.failedPayment,
      summary: 'ComBank Q+ payment declined' + (amount == null ? '' : ' · LKR ' + formatCents(amount)),
      amountCents: amount, amountLabel: 'Declined amount', status: 'DECLINED', note: 'A declined payment is not a completed expense.',
    );
  }

  if (from == 'cdswarrantdetails@cse.lk') {
    final issuer = _field(body, 'Issuer Name'), code = _field(body, 'Security Code'), recordDate = _dateAfter(body, 'Record Date');
    final m = RegExp(r'dividend of\s+rs\.?\s*([\d,]+(?:\.\d{1,2})?)\s+per share', caseSensitive: false).firstMatch(body);
    final amount = m == null ? null : _money(m.group(1)!);
    return EmailTemplateMatch(
      templateId: 'cse_dividend_entitlement_v1', kind: EmailDocumentKind.dividendEntitlement,
      summary: 'Dividend entitlement' + (issuer == null ? '' : ' · ' + issuer) + (amount == null ? '' : ' · LKR ' + formatCents(amount) + ' per share'),
      amountCents: amount, amountLabel: 'Dividend per share', date: recordDate, reference: code, merchant: issuer,
      note: 'Per-share value and record date are not the net amount received. Wait for payment advice or a bank credit.',
    );
  }

  if (from == 'cdse-warrants@cds.lk' || from == 'cdse-warrants@cse.lk') return const EmailTemplateMatch(
    templateId: 'cds_dividend_warrant_v1', kind: EmailDocumentKind.dividendWarrant,
    summary: 'CDS dividend e-warrant and tax-certificate attachment',
    note: 'The PDF is password-protected using the CDS account number. Ask the user to enter it for local import; do not derive, transmit or store it. The PDF contains the actual warrant/tax details and net remittance amount.',
  );

  if (from == 'documentation@nestorstockbrokers.lk') return const EmailTemplateMatch(
    templateId: 'nestor_trade_confirmation_v1', kind: EmailDocumentKind.tradeConfirmation,
    summary: 'Nestor stock-trade confirmation PDF',
    note: 'The attachment contains trade date, settlement date, shares, price, fees and net settlement. This is an investment transaction, not ordinary household spending.',
  );

  if (from == 'dbauto.email14@db.com' || from == 'dbauto.email21@db.com') return const EmailTemplateMatch(
    templateId: 'deutsche_dividend_advice_v1', kind: EmailDocumentKind.paymentConfirmation,
    summary: 'Dividend payment advice PDF',
    note: 'The attachment contains value date, gross dividend, tax deduction, net dividend and bank reference. Parse the PDF locally; do not infer income from the subject.',
  );

  if (from == 'noreply@ceyins.lk') {
    final date = _dateAfter(body, 'paid on');
    final issuer = subject.replaceFirst(RegExp(r'^DIVIDEND WARRANT\s*-\s*', caseSensitive: false), '').trim();
    return EmailTemplateMatch(
      templateId: 'ceylinco_dividend_warrant_v1',
      kind: EmailDocumentKind.paymentConfirmation,
      summary: 'Dividend warrant' + (issuer.isEmpty ? '' : ' · ' + issuer) +
          (date == null ? '' : ' · paid ' + formatDate(date)) + ' · amount in attachment',
      date: date, dateLabel: 'Payment date', merchant: issuer.isEmpty ? 'Dividend issuer' : issuer,
      status: 'PAID',
      note: 'The PDF contains share quantity, gross dividend, AIT, net dividend and payment method. Import the attachment locally to extract the net amount. Do not retain account number, NIC, TIN, name or address from the PDF.',
    );
  }

  if (from == 'no-reply-cmp@dialog.lk') return const EmailTemplateMatch(
    templateId: 'dialog_subscription_order_v1', kind: EmailDocumentKind.subscriptionOrder,
    summary: 'Dialog subscription order acknowledgement with PDF attachments',
    note: 'The attachment contains amount payable and monthly rental. An order acknowledgement is not proof of payment.',
  );

  const statements = {
    'e-statements@sampath.lk', 'e-statement@combank.net', 'hnbcardstatement@hnb.lk',
    'e-statements@hnb.lk', 'estatement@info.nationstrust.com', 'cdsestatements@cse.lk',
  };
  if (statements.contains(from)) return EmailTemplateMatch(
    templateId: 'statement_notice_' + from, kind: EmailDocumentKind.statementNotice,
    summary: 'Financial statement attachment · ' + subject,
    note: 'The PDF may be password-protected. Ask for the password only at import time; never derive or store it from personal details.',
  );

  return null;
}
