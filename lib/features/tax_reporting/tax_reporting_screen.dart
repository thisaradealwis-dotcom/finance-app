import 'package:flutter/material.dart';

import '../../entry.dart';
import 'tax_reporting.dart';

/// Standalone report screen. It deliberately accepts user-confirmed tax
/// amounts rather than silently treating every ledger income as taxable.
class TaxReportingScreen extends StatefulWidget {
  const TaxReportingScreen({super.key});

  @override
  State<TaxReportingScreen> createState() => _TaxReportingScreenState();
}

class _TaxReportingScreenState extends State<TaxReportingScreen> {
  final _employment = TextEditingController();
  final _business = TextEditingController();
  final _investment = TextEditingController();
  final _other = TextEditingController();
  final _foreignService = TextEditingController();
  final _foreignSource = TextEditingController();
  final _taxableForeignService = TextEditingController();
  final _taxableForeignSource = TextEditingController();
  final _otherReliefs = TextEditingController(text: '0');
  final _taxPaid = TextEditingController(text: '0');
  final _capitalGainsBefore = TextEditingController(text: '0');
  final _capitalGainsAfter = TextEditingController(text: '0');
  final _capitalGainsTaxPaid = TextEditingController(text: '0');

  int _yearStart = 2026;
  bool _eligibleForPersonalRelief = false;
  SriLankanTaxReportResult? _result;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _employment,
      _business,
      _investment,
      _other,
      _foreignService,
      _foreignSource,
      _taxableForeignService,
      _taxableForeignSource,
      _otherReliefs,
      _taxPaid,
      _capitalGainsBefore,
      _capitalGainsAfter,
      _capitalGainsTaxPaid,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  int? _amount(TextEditingController controller) {
    final value = controller.text.trim();
    if (value.isEmpty) return 0;
    return parseCents(value);
  }

  void _calculate() {
    final employment = _amount(_employment);
    final business = _amount(_business);
    final investment = _amount(_investment);
    final other = _amount(_other);
    final foreignService = _amount(_foreignService);
    final foreignSource = _amount(_foreignSource);
    final taxableForeignService = _taxableForeignService.text.trim().isEmpty
        ? null
        : _amount(_taxableForeignService);
    final taxableForeignSource = _taxableForeignSource.text.trim().isEmpty
        ? null
        : _amount(_taxableForeignSource);
    final otherReliefs = _amount(_otherReliefs);
    final taxPaid = _amount(_taxPaid);
    final gainsBefore = _amount(_capitalGainsBefore);
    final gainsAfter = _amount(_capitalGainsAfter);
    final gainsTaxPaid = _amount(_capitalGainsTaxPaid);

    final requiredValues = [
      employment,
      business,
      investment,
      other,
      foreignService,
      foreignSource,
      otherReliefs,
      taxPaid,
      gainsBefore,
      gainsAfter,
      gainsTaxPaid,
    ];
    if (requiredValues.any((value) => value == null) ||
        (_taxableForeignService.text.trim().isNotEmpty &&
            taxableForeignService == null) ||
        (_taxableForeignSource.text.trim().isNotEmpty &&
            taxableForeignSource == null)) {
      setState(() {
        _result = null;
        _error = 'Enter valid LKR amounts using up to two decimal places.';
      });
      return;
    }

    try {
      final gains = <TaxableCapitalGain>[
        if (gainsBefore! > 0)
          TaxableCapitalGain(
            realisationDate: DateTime(_yearStart, 4, 1),
            taxableGainCents: gainsBefore,
          ),
        if (gainsAfter! > 0)
          TaxableCapitalGain(
            realisationDate: _yearStart == 2026
                ? DateTime(2026, 6, 3)
                : DateTime(2025, 4, 1),
            taxableGainCents: gainsAfter,
          ),
      ];
      final result = SriLankanTaxCalculator.calculate(
        SriLankanTaxReportInput(
          yearOfAssessmentStart: _yearStart,
          income: TaxIncomeAmounts(
            employmentCents: employment!,
            businessProfitCents: business!,
            investmentIncomeCents: investment!,
            otherAssessableIncomeCents: other!,
            foreignServiceIncomeCents: foreignService!,
            foreignSourceIncomeCents: foreignSource!,
          ),
          eligibleForPersonalRelief: _eligibleForPersonalRelief,
          otherReliefsCents: otherReliefs!,
          apitAndOtherIncomeTaxPaidCents: taxPaid!,
          capitalGains: gains,
          capitalGainsTaxPaidCents: gainsTaxPaid!,
          taxableForeignServiceIncomeCents: taxableForeignService,
          taxableForeignSourceIncomeCents: taxableForeignSource,
        ),
      );
      setState(() {
        _result = result;
        _error = null;
      });
    } on ArgumentError catch (error) {
      setState(() {
        _result = null;
        _error = error.message.toString();
      });
    }
  }

  Widget _moneyField(
    TextEditingController controller,
    String label, {
    String? helper,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          prefixText: 'LKR ',
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget _resultRow(String label, int cents, {bool bold = false}) {
    final style = bold ? const TextStyle(fontWeight: FontWeight.bold) : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label, style: style)),
          Text('LKR ' + formatCents(cents), style: style),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tax report')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Sri Lanka individual income-tax estimate',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            value: _yearStart,
            decoration: const InputDecoration(
              labelText: 'Year of assessment',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 2025, child: Text('2025/2026')),
              DropdownMenuItem(value: 2026, child: Text('2026/2027')),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _yearStart = value;
                if (value == 2025) _capitalGainsAfter.clear();
                _result = null;
              });
            },
          ),
          const SizedBox(height: 12),
          const Text(
            'Enter annual assessable amounts, not monthly amounts. '
            'For business, enter taxable profit rather than sales turnover. '
            'Use amounts after checking the applicable tax rules.',
          ),
          const SizedBox(height: 12),
          _moneyField(_employment, 'Employment income'),
          _moneyField(
            _business,
            'Business profit (excluding foreign service income below)',
          ),
          _moneyField(
            _investment,
            'Investment income',
            helper: 'Enter gross assessable investment income only where it is taxable in your circumstances. Exclude income subject to final withholding tax; do not deduct non-final AIT/WHT here—enter eligible credits separately below.',
          ),
          _moneyField(
            _other,
            'Other assessable income (excluding foreign income below)',
            helper: 'Enter only income taxed at normal progressive rates. Exclude terminal benefits and income subject to special rates; this estimate does not calculate those rules.',
          ),
          _moneyField(
            _foreignService,
            'Qualifying foreign-service profit (LKR)',
            helper: 'Only services rendered to a person for use outside Sri Lanka, received in foreign currency and remitted through a bank to Sri Lanka. Enter assessable profit after allowable expenses, not turnover. Enter the LKR equivalent using the exchange-rate basis accepted for your IRD return.',
          ),
          _moneyField(
            _foreignSource,
            'Qualifying foreign-source gains/profits (LKR)',
            helper: 'Only assessable gains/profits from a foreign source, earned in foreign currency and remitted through a bank to Sri Lanka. Enter the LKR equivalent using the exchange-rate basis accepted for your IRD return.',
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _eligibleForPersonalRelief,
            onChanged: (value) => setState(() {
              _eligibleForPersonalRelief = value ?? false;
              _result = null;
            }),
            title: const Text('Eligible for LKR 1,800,000 personal relief'),
            subtitle: const Text(
              'For a Sri Lankan resident or a non-resident citizen. '
              'Confirm your status before selecting.',
            ),
          ),
          _moneyField(
            _otherReliefs,
            'Other confirmed reliefs',
            helper: 'Only deductions legally allowed against aggregate assessable income; verify eligibility.',
          ),
          const Divider(height: 28),
          const Text(
            'Foreign-income taxable allocation',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const Text(
            'The IRD return calculates total taxable income after reliefs, then classifies the taxable portion under the applicable rate. Enter only the portion of each qualifying foreign-income category that remains taxable after allocating reliefs/qualifying payments. These amounts must not exceed the gross qualifying amounts above or total taxable income. If you cannot confirm the allocation, do not guess.',
          ),
          const SizedBox(height: 12),
          _moneyField(
            _taxableForeignService,
            'Taxable foreign-service income after reliefs',
          ),
          _moneyField(
            _taxableForeignSource,
            'Taxable foreign-source income after reliefs',
          ),
          _moneyField(
            _taxPaid,
            'APIT / non-final AIT or WHT tax credits',
            helper: 'Enter only credits supported by certificates. Do not include final withholding tax (final WHT).',
          ),
          const Divider(height: 28),
          const Text(
            'Capital gains from investment assets',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const Text(
            'Enter taxable gains only, after checking exemptions and cost basis. '
            'The listed-share and principal-residence rules are not assessed '
            'automatically by this estimate.',
          ),
          const SizedBox(height: 12),
          _moneyField(
            _capitalGainsBefore,
            _yearStart == 2026
                ? 'Taxable gains realised before 3 June 2026'
                : 'Taxable gains realised during 2025/2026',
          ),
          if (_yearStart == 2026)
            _moneyField(
              _capitalGainsAfter,
              'Taxable gains realised on / after 3 June 2026',
            ),
          _moneyField(_capitalGainsTaxPaid, 'Capital gains tax already paid'),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _calculate,
            child: const Text('Calculate tax estimate'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          if (_result != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Estimated tax summary',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    _resultRow('Assessable income', _result!.assessableIncomeCents),
                    _resultRow('Personal relief', _result!.personalReliefCents),
                    _resultRow('Other reliefs', _result!.otherReliefsCents),
                    _resultRow('Taxable income', _result!.taxableIncomeCents),
                    _resultRow('Normal-rate taxable income', _result!.normalRateTaxableIncomeCents),
                    _resultRow('Foreign special-rate taxable income', _result!.specialRateTaxableIncomeCents),
                    _resultRow('Tax on normal-rate income', _result!.normalRateIncomeTaxCents),
                    _resultRow('Tax on qualifying foreign income (6% / 15%)', _result!.specialRateIncomeTaxCents),
                    _resultRow('Estimated income tax', _result!.incomeTaxCents),
                    _resultRow(
                      'Estimated capital gains tax',
                      _result!.capitalGainsTaxCents,
                    ),
                    _resultRow('Total estimated tax', _result!.totalTaxCents, bold: true),
                    _resultRow('Tax already paid', _result!.totalTaxPaidCents),
                    const Divider(),
                    _resultRow(
                      _result!.balanceCents >= 0
                          ? 'Estimated remaining tax'
                          : 'Tax paid exceeds this estimate',
                      _result!.balanceCents.abs(),
                      bold: true,
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Text(
            'This is an estimate, not a tax return or filing instruction. '
            'It does not automatically classify ledger entries, validate '
            'reliefs, determine tax residency, assess exemptions, or calculate '
            'all special tax treatments. Check the current Inland Revenue '
            'Department guidance or a qualified tax professional before filing.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }
}
