import 'package:finance_app/features/tax_reporting/tax_reporting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SriLankanTaxCalculator progressive income tax', () {
    test('applies personal relief before progressive bands', () {
      final result = SriLankanTaxCalculator.calculate(
        const SriLankanTaxReportInput(
          yearOfAssessmentStart: 2026,
          income: TaxIncomeAmounts(employmentCents: 360000000),
          eligibleForPersonalRelief: true,
        ),
      );

      expect(result.assessableIncomeCents, 360000000);
      expect(result.personalReliefCents, 180000000);
      expect(result.taxableIncomeCents, 180000000);
      // LKR 1,000,000 at 6% + LKR 500,000 at 18% + LKR 300,000 at 24%.
      expect(result.incomeTaxCents, 22200000);
    });

    test('does not apply personal relief to an ineligible taxpayer', () {
      final result = SriLankanTaxCalculator.calculate(
        const SriLankanTaxReportInput(
          yearOfAssessmentStart: 2026,
          income: TaxIncomeAmounts(otherAssessableIncomeCents: 100000000),
          eligibleForPersonalRelief: false,
        ),
      );
      expect(result.personalReliefCents, 0);
      expect(result.taxableIncomeCents, 100000000);
      expect(result.incomeTaxCents, 6000000);
    });

    test('does not allow relief to create negative taxable income', () {
      final result = SriLankanTaxCalculator.calculate(
        const SriLankanTaxReportInput(
          yearOfAssessmentStart: 2025,
          income: TaxIncomeAmounts(employmentCents: 10000000),
          eligibleForPersonalRelief: true,
        ),
      );
      expect(result.taxableIncomeCents, 0);
      expect(result.incomeTaxCents, 0);
    });

    test('calculates all progressive bands and the top marginal rate', () {
      // LKR 3,000,000 taxable: 60,000 + 90,000 + 120,000 + 150,000
      // + 180,000 = LKR 600,000.
      expect(
        SriLankanTaxCalculator.calculateProgressiveIncomeTaxCents(300000000),
        60000000,
      );
    });

    test('rounds each band to the nearest cent using half-up rounding', () {
      expect(
        SriLankanTaxCalculator.calculateProgressiveIncomeTaxCents(1),
        0,
      );
      // 425 cents × 6% = 25.5 cents, rounded half-up to 26 cents.
      expect(
        SriLankanTaxCalculator.calculateProgressiveIncomeTaxCents(425),
        26,
      );
    });
  });

  group('Capital gains tax', () {
    test('uses 10 percent before 3 June 2026 and 15 percent from that date', () {
      final result = SriLankanTaxCalculator.calculate(
        SriLankanTaxReportInput(
          yearOfAssessmentStart: 2026,
          income: const TaxIncomeAmounts(),
          eligibleForPersonalRelief: true,
          capitalGains: [
            TaxableCapitalGain(
              realisationDate: DateTime(2026, 6, 2),
              taxableGainCents: 10000000,
            ),
            TaxableCapitalGain(
              realisationDate: DateTime(2026, 6, 3),
              taxableGainCents: 10000000,
            ),
          ],
        ),
      );
      expect(result.capitalGainsBeforeRateChangeCents, 10000000);
      expect(result.capitalGainsAfterRateChangeCents, 10000000);
      expect(result.capitalGainsTaxCents, 2500000);
      expect(result.personalReliefCents, 180000000);
    });

    test('rejects capital gains outside the selected year of assessment', () {
      expect(
        () => SriLankanTaxCalculator.calculate(
          SriLankanTaxReportInput(
            yearOfAssessmentStart: 2026,
            income: const TaxIncomeAmounts(),
            eligibleForPersonalRelief: true,
            capitalGains: [
              TaxableCapitalGain(
                realisationDate: DateTime(2027, 4, 1),
                taxableGainCents: 100,
              ),
            ],
          ),
        ),
        throwsArgumentError,
      );
    });

    test('rejects negative income, relief and tax-paid values', () {
      expect(
        () => SriLankanTaxCalculator.calculate(
          const SriLankanTaxReportInput(
            yearOfAssessmentStart: 2026,
            income: TaxIncomeAmounts(employmentCents: -1),
            eligibleForPersonalRelief: true,
          ),
        ),
        throwsArgumentError,
      );
      expect(
        () => SriLankanTaxCalculator.calculate(
          const SriLankanTaxReportInput(
            yearOfAssessmentStart: 2026,
            income: TaxIncomeAmounts(),
            eligibleForPersonalRelief: true,
            otherReliefsCents: -1,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('reports tax credits and remaining balance separately', () {
      final result = SriLankanTaxCalculator.calculate(
        const SriLankanTaxReportInput(
          yearOfAssessmentStart: 2026,
          income: TaxIncomeAmounts(employmentCents: 360000000),
          eligibleForPersonalRelief: true,
          apitAndOtherIncomeTaxPaidCents: 20000000,
          capitalGainsTaxPaidCents: 1000000,
        ),
      );
      expect(result.totalTaxCents, 22200000);
      expect(result.totalTaxPaidCents, 21000000);
      expect(result.balanceCents, 1200000);
    });

    test('rejects unsupported tax years instead of reusing old rates', () {
      expect(
        () => SriLankanTaxCalculator.calculate(
          const SriLankanTaxReportInput(
            yearOfAssessmentStart: 2027,
            income: TaxIncomeAmounts(),
            eligibleForPersonalRelief: true,
          ),
        ),
        throwsArgumentError,
      );
    });
  });
  group('Qualifying foreign income special rates', () {
    test('applies 6% to first LKR 1m and 15% to the balance', () {
      expect(
        SriLankanTaxCalculator.calculateForeignIncomeTaxCents(200000000),
        21000000,
      );
    });

    test('applies foreign special rate to combined service and foreign-source taxable income', () {
      final result = SriLankanTaxCalculator.calculate(
        const SriLankanTaxReportInput(
          yearOfAssessmentStart: 2026,
          income: TaxIncomeAmounts(
            employmentCents: 200000000,
            foreignServiceIncomeCents: 100000000,
            foreignSourceIncomeCents: 100000000,
          ),
          eligibleForPersonalRelief: false,
          taxableForeignServiceIncomeCents: 100000000,
          taxableForeignSourceIncomeCents: 100000000,
        ),
      );

      expect(result.assessableIncomeCents, 400000000);
      expect(result.taxableIncomeCents, 400000000);
      expect(result.normalRateTaxableIncomeCents, 200000000);
      expect(result.specialRateTaxableIncomeCents, 200000000);
      expect(result.normalRateIncomeTaxCents, 27000000);
      // Local income has used the 6% band, so all foreign income is at 15%.
      expect(result.specialRateIncomeTaxCents, 30000000);
      expect(result.incomeTaxCents, 57000000);
    });

    test('gives foreign income only the unused part of the 6% band', () {
      // LKR 400,000 local leaves 600,000 at 6%; the other 1,400,000 is at 15%.
      expect(
        SriLankanTaxCalculator.calculateForeignIncomeTaxCents(200000000,
            normalTaxableCents: 40000000),
        3600000 + 21000000,
      );
    });

    test('matches IRD example 6: foreign employment at 15% beside local income', () {
      expect(
        SriLankanTaxCalculator.calculateForeignIncomeTaxCents(1638000000,
            normalTaxableCents: 253500000),
        245700000,
      );
    });

    test('requires explicit post-relief classification for qualifying foreign income', () {
      expect(
        () => SriLankanTaxCalculator.calculate(
          const SriLankanTaxReportInput(
            yearOfAssessmentStart: 2026,
            income: TaxIncomeAmounts(foreignServiceIncomeCents: 200000000),
            eligibleForPersonalRelief: false,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('rejects special-rate allocation above the qualifying gross amount', () {
      expect(
        () => SriLankanTaxCalculator.calculate(
          const SriLankanTaxReportInput(
            yearOfAssessmentStart: 2026,
            income: TaxIncomeAmounts(foreignSourceIncomeCents: 100000000),
            eligibleForPersonalRelief: false,
            taxableForeignSourceIncomeCents: 100000001,
          ),
        ),
        throwsArgumentError,
      );
    });
  });

}
