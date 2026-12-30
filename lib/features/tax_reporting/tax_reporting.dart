/// Sri Lankan individual income-tax reporting calculations.
///
/// This module is deliberately independent of the app store. Callers must
/// provide amounts that have been reviewed and classified by the user.
/// All money is represented as integer LKR cents.
///
/// Rule sources: IRD PN/IT/2025-01 (Y/A 2025/26 rates and personal relief); Inland Revenue (Amendment) Act No. 2 of 2025; Inland Revenue (Amendment) Act No. 11 of 2026; IRD CGT guidance (individual rate change effective 3 June 2026); IRD guidance for qualifying foreign income. The app supports only the explicitly tested rules below.
class TaxIncomeAmounts {
  const TaxIncomeAmounts({
    this.employmentCents = 0,
    this.businessProfitCents = 0,
    this.investmentIncomeCents = 0,
    this.otherAssessableIncomeCents = 0,
    this.foreignServiceIncomeCents = 0,
    this.foreignSourceIncomeCents = 0,
  });

  final int employmentCents;
  final int businessProfitCents;
  final int investmentIncomeCents;
  final int otherAssessableIncomeCents;
  /// Assessable qualifying service-export profits (after allowable expenses, before tax reliefs), received in foreign currency
  /// and remitted through a bank to Sri Lanka.
  final int foreignServiceIncomeCents;
  /// Assessable qualifying foreign-source gains/profits (before tax reliefs), earned in foreign currency
  /// and remitted through a bank to Sri Lanka.
  final int foreignSourceIncomeCents;

  int get totalCents =>
      employmentCents +
      businessProfitCents +
      investmentIncomeCents +
      otherAssessableIncomeCents +
      foreignServiceIncomeCents +
      foreignSourceIncomeCents;

  void validate() {
    if (employmentCents < 0 ||
        businessProfitCents < 0 ||
        investmentIncomeCents < 0 ||
        otherAssessableIncomeCents < 0 ||
        foreignServiceIncomeCents < 0 ||
        foreignSourceIncomeCents < 0) {
      throw ArgumentError('Income amounts cannot be negative.');
    }
  }
}

/// A gain already determined by the user to be a taxable gain from an
/// investment asset. This module does not decide whether an asset is exempt,
/// whether the cost basis is correct, or whether a disposal is in scope.
class TaxableCapitalGain {
  const TaxableCapitalGain({
    required this.realisationDate,
    required this.taxableGainCents,
  });

  final DateTime realisationDate;
  final int taxableGainCents;
}

class SriLankanTaxReportInput {
  const SriLankanTaxReportInput({
    required this.yearOfAssessmentStart,
    required this.income,
    required this.eligibleForPersonalRelief,
    this.otherReliefsCents = 0,
    this.apitAndOtherIncomeTaxPaidCents = 0,
    this.capitalGains = const [],
    this.capitalGainsTaxPaidCents = 0,
    this.taxableForeignServiceIncomeCents,
    this.taxableForeignSourceIncomeCents,
  });

  /// 2025 represents Y/A 2025/2026 (1 Apr 2025–31 Mar 2026).
  /// 2026 represents Y/A 2026/2027 (1 Apr 2026–31 Mar 2027).
  final int yearOfAssessmentStart;
  final TaxIncomeAmounts income;

  /// True only when the taxpayer is resident in Sri Lanka or is a
  /// non-resident citizen eligible for the statutory personal relief.
  final bool eligibleForPersonalRelief;

  /// Additional reliefs manually confirmed by the taxpayer/adviser.
  /// Do not enter an amount unless eligibility has been checked.
  final int otherReliefsCents;

  /// APIT, AIT/WHT or other income-tax credits already paid for this income.
  final int apitAndOtherIncomeTaxPaidCents;

  /// Gains already checked and entered as taxable investment-asset gains.
  final List<TaxableCapitalGain> capitalGains;
  final int capitalGainsTaxPaidCents;

  /// User-confirmed taxable portions after reliefs, matching the foreign
  /// service/foreign-source special-rate classification in IRD Schedule 8.
  /// Nullable so a missing classification cannot silently default to normal rates.
  final int? taxableForeignServiceIncomeCents;
  final int? taxableForeignSourceIncomeCents;
}

class SriLankanTaxReportResult {
  const SriLankanTaxReportResult({
    required this.yearOfAssessmentStart,
    required this.assessableIncomeCents,
    required this.personalReliefCents,
    required this.otherReliefsCents,
    required this.taxableIncomeCents,
    required this.incomeTaxCents,
    required this.normalRateTaxableIncomeCents,
    required this.specialRateTaxableIncomeCents,
    required this.normalRateIncomeTaxCents,
    required this.specialRateIncomeTaxCents,
    required this.capitalGainsBeforeRateChangeCents,
    required this.capitalGainsAfterRateChangeCents,
    required this.capitalGainsTaxCents,
    required this.incomeTaxPaidCents,
    required this.capitalGainsTaxPaidCents,
  });

  final int yearOfAssessmentStart;
  final int assessableIncomeCents;
  final int personalReliefCents;
  final int otherReliefsCents;
  final int taxableIncomeCents;
  final int incomeTaxCents;
  final int normalRateTaxableIncomeCents;
  final int specialRateTaxableIncomeCents;
  final int normalRateIncomeTaxCents;
  final int specialRateIncomeTaxCents;
  final int capitalGainsBeforeRateChangeCents;
  final int capitalGainsAfterRateChangeCents;
  final int capitalGainsTaxCents;
  final int incomeTaxPaidCents;
  final int capitalGainsTaxPaidCents;

  int get totalTaxCents => incomeTaxCents + capitalGainsTaxCents;
  int get totalTaxPaidCents => incomeTaxPaidCents + capitalGainsTaxPaidCents;
  int get balanceCents => totalTaxCents - totalTaxPaidCents;
}

class SriLankanTaxCalculator {
  static const int personalReliefCents = 180000000; // LKR 1,800,000
  static const int capitalGainsRateChangeYear = 2026;
  static const int capitalGainsRateChangeMonth = 6;
  static const int capitalGainsRateChangeDay = 3;

  /// Tax years for which this module has an explicitly verified rule set.
  static const supportedYearsOfAssessment = [2025, 2026];

  /// Calculates normal individual income tax on taxable income after relief.
  /// Rates: 6%, 18%, 24%, 30%, 36% over successive LKR 1m/500k bands.
  static int calculateProgressiveIncomeTaxCents(int taxableIncomeCents) {
    if (taxableIncomeCents < 0) {
      throw ArgumentError.value(taxableIncomeCents, 'taxableIncomeCents');
    }

    const bands = <(int, int)>[
      (100000000, 600), // LKR 1,000,000 at 6%, rate in basis points.
      (50000000, 1800),
      (50000000, 2400),
      (50000000, 3000),
    ];

    var remaining = taxableIncomeCents;
    var tax = 0;
    for (final band in bands) {
      final slice = remaining < band.$1 ? remaining : band.$1;
      tax += _percentageHalfUp(slice, band.$2);
      remaining -= slice;
      if (remaining == 0) return tax;
    }
    tax += _percentageHalfUp(remaining, 3600);
    return tax;
  }

  static SriLankanTaxReportResult calculate(
    SriLankanTaxReportInput input,
  ) {
    if (!supportedYearsOfAssessment.contains(input.yearOfAssessmentStart)) {
      throw ArgumentError(
        'Tax rules are not configured for Y/A ' +
            input.yearOfAssessmentStart.toString() +
            '/' +
            (input.yearOfAssessmentStart + 1).toString() +
            '.',
      );
    }
    input.income.validate();
    if (input.otherReliefsCents < 0 ||
        input.apitAndOtherIncomeTaxPaidCents < 0 ||
        input.capitalGainsTaxPaidCents < 0) {
      throw ArgumentError('Reliefs and tax-paid amounts cannot be negative.');
    }

    final assessable = input.income.totalCents;
    final personalRelief =
        input.eligibleForPersonalRelief ? personalReliefCents : 0;
    final totalReliefs = personalRelief + input.otherReliefsCents;
    final taxable = assessable > totalReliefs ? assessable - totalReliefs : 0;

    final taxableForeignService = input.taxableForeignServiceIncomeCents;
    final taxableForeignSource = input.taxableForeignSourceIncomeCents;
    if ((input.income.foreignServiceIncomeCents > 0 &&
            taxableForeignService == null) ||
        (input.income.foreignSourceIncomeCents > 0 &&
            taxableForeignSource == null)) {
      throw ArgumentError(
        'Confirm the taxable foreign-service and foreign-source amounts after reliefs. '
        'Do not assume the full gross amount is taxable.',
      );
    }
    final foreignServiceTaxable = taxableForeignService ?? 0;
    final foreignSourceTaxable = taxableForeignSource ?? 0;
    if (foreignServiceTaxable < 0 || foreignSourceTaxable < 0) {
      throw ArgumentError('Special-rate taxable income cannot be negative.');
    }
    if (foreignServiceTaxable > input.income.foreignServiceIncomeCents ||
        foreignSourceTaxable > input.income.foreignSourceIncomeCents) {
      throw ArgumentError(
        'Special-rate taxable income cannot exceed its qualifying gross income.',
      );
    }
    final specialTaxable = foreignServiceTaxable + foreignSourceTaxable;
    if (specialTaxable > taxable) {
      throw ArgumentError(
        'Foreign special-rate taxable income cannot exceed total taxable income after reliefs.',
      );
    }
    final normalTaxable = taxable - specialTaxable;
    final normalIncomeTax = calculateProgressiveIncomeTaxCents(normalTaxable);
    final specialIncomeTax = calculateForeignIncomeTaxCents(specialTaxable);
    final incomeTax = normalIncomeTax + specialIncomeTax;

    var gainsBefore = 0;
    var gainsAfter = 0;
    for (final gain in input.capitalGains) {
      if (gain.taxableGainCents < 0) {
        throw ArgumentError('Taxable capital gains cannot be negative.');
      }
      final date = gain.realisationDate;
      final changed = DateTime(
        capitalGainsRateChangeYear,
        capitalGainsRateChangeMonth,
        capitalGainsRateChangeDay,
      );
      if (date.isBefore(DateTime(input.yearOfAssessmentStart, 4, 1)) ||
          !date.isBefore(DateTime(input.yearOfAssessmentStart + 1, 4, 1))) {
        throw ArgumentError('Capital gain date is outside the selected tax year.');
      }
      if (date.isBefore(changed)) {
        gainsBefore += gain.taxableGainCents;
      } else {
        gainsAfter += gain.taxableGainCents;
      }
    }

    // Individual CGT: 10% up to 2 June 2026; 15% from 3 June 2026.
    // The personal relief is not applied to capital gains.
    final capitalGainsTax = _percentageHalfUp(gainsBefore, 1000) +
        _percentageHalfUp(gainsAfter, 1500);

    return SriLankanTaxReportResult(
      yearOfAssessmentStart: input.yearOfAssessmentStart,
      assessableIncomeCents: assessable,
      personalReliefCents: personalRelief,
      otherReliefsCents: input.otherReliefsCents,
      taxableIncomeCents: taxable,
      incomeTaxCents: incomeTax,
      normalRateTaxableIncomeCents: normalTaxable,
      specialRateTaxableIncomeCents: specialTaxable,
      normalRateIncomeTaxCents: normalIncomeTax,
      specialRateIncomeTaxCents: specialIncomeTax,
      capitalGainsBeforeRateChangeCents: gainsBefore,
      capitalGainsAfterRateChangeCents: gainsAfter,
      capitalGainsTaxCents: capitalGainsTax,
      incomeTaxPaidCents: input.apitAndOtherIncomeTaxPaidCents,
      capitalGainsTaxPaidCents: input.capitalGainsTaxPaidCents,
    );
  }

  /// IRD special rate for qualifying foreign service and foreign-source income:
  /// first LKR 1,000,000 at 6%, balance at 15% (maximum rate).
  /// Implementation note: the current estimate combines qualifying foreign-service
  /// and foreign-source income into one special-rate pool. Mixed-source allocation
  /// must be verified against current IRD return instructions before filing.
  static int calculateForeignIncomeTaxCents(int taxableIncomeCents) {
    if (taxableIncomeCents < 0) {
      throw ArgumentError.value(taxableIncomeCents, 'taxableIncomeCents');
    }
    const firstBandCents = 100000000; // LKR 1,000,000
    final first = taxableIncomeCents < firstBandCents
        ? taxableIncomeCents
        : firstBandCents;
    final balance = taxableIncomeCents - first;
    return _percentageHalfUp(first, 600) + _percentageHalfUp(balance, 1500);
  }

  static int _percentageHalfUp(int amountCents, int rateBasisPoints) {
    final numerator = amountCents * rateBasisPoints;
    return (numerator + 5000) ~/ 10000;
  }
}
