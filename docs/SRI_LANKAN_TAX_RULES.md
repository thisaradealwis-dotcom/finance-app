# Sri Lankan individual tax rules supported by the Finance App

**Scope:** Estimate-only calculations for years of assessment 2025/2026 and 2026/2027. The app deliberately rejects unsupported assessment years rather than silently reusing an old rate table.

## Rules implemented

### Personal relief

LKR 1,800,000 per year is applied only when the user confirms eligibility as a Sri Lankan resident individual or a non-resident citizen of Sri Lanka. It is not applied against capital gains.

### Normal progressive individual income tax

The supported progressive bands are:

| Taxable income band | Rate |
|---|---:|
| First LKR 1,000,000 | 6% |
| Next LKR 500,000 | 18% |
| Next LKR 500,000 | 24% |
| Next LKR 500,000 | 30% |
| Balance | 36% |

### Qualifying foreign income

The calculator applies the supported special-rate schedule to user-confirmed taxable qualifying foreign-service and foreign-source income: first LKR 1,000,000 at 6%, and the balance at 15%. The user must confirm that the income meets the statutory foreign-currency and bank-remittance conditions and must enter the taxable portion after relief allocation. The calculator does not infer eligibility.

### Capital gains tax

For an individual, the implemented rate is 10% for taxable investment-asset gains realised up to 2 June 2026 and 15% for gains realised from 3 June 2026. The calculator accepts only gains already classified by the user as taxable investment-asset gains. It does not determine exemptions, investment-asset status, cost basis or residence exemptions.

## 2026 amendment limitations

The Inland Revenue (Amendment) Act No. 11 of 2026 includes changes beyond the rate calculations above. The app does **not** automatically:
- apply qualifying-payment carry-forward rules;
- identify and exclude qualifying life-insurance policy proceeds;
- decide whether a motor-vehicle disposal is trading stock, a depreciable asset or an excluded personal-asset disposal;
- test the statutory restrictions for large cash/non-account-payee payments;
- calculate every special regime, terminal benefit, final withholding tax or monthly APIT payroll table.

The user must classify income and enter only confirmed assessable amounts and reliefs. The current implementation combines the two qualifying foreign-income categories into one special-rate pool; mixed-source allocation must be checked against the current IRD return instructions. The tax screen warns that this is an estimate, not a tax return or filing instruction.

## Sources

- [IRD Notice PN/IT/2025-01 — personal relief and individual tax-rate amendments](https://www.ird.gov.lk/ta/Lists/Latest%20News%20and%20Notices/Attachments/663/PN_IT_2025-01_26032025_T.pdf)
- [Inland Revenue (Amendment) Act No. 2 of 2025](https://www.ird.gov.lk/en/publications/Acts_Income%20Tax_2017/IR_Act_No_02-2025_E.pdf)
- [Inland Revenue (Amendment) Act No. 11 of 2026](https://www.ird.gov.lk/en/publications/Acts_Income%20Tax_2017/IR_Act_No_11-2026_E.pdf)
- [IRD Income Tax guidance](https://www.ird.gov.lk/en/Type%20of%20Taxes/SitePages/Income%20Tax.aspx?menuid=1201)
- [IRD Capital Gains Tax guidance](https://www.ird.gov.lk/en/Type%20of%20Taxes/SitePages/Capital%20Gain%20Tax%20%28CGT%29.aspx)

**Maintenance rule:** Before adding a new assessment year, verify the current IRD Act, notices, circulars and tax tables; add tests for each changed rate/date/eligibility rule. Do not extend `supportedYearsOfAssessment` until the new rule set is independently checked.
