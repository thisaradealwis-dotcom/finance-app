# Stage 5 — Monthly Budget and Planning

## Included
- Monthly expected income target, stored per calendar month.
- Expense-category spending limits, stored per calendar month.
- Actual income and expenses compared with the selected month's plan.
- Category-level spent, remaining and over-budget indicators.
- Planned surplus/shortfall calculated as expected income less the sum of category limits.
- Loan/card monthly payments and recurring-bill amounts displayed as a separate reference.
- Monthly plans included in version 3 backups; version 1 and 2 backups remain readable.
- Budget data stored in the encrypted local SQLCipher database.

## Calculation boundaries
The planned surplus is a planning calculation, not a bank balance or guaranteed cash-flow forecast. Actual income and expenses include only transactions entered for the selected month. Existing account payments and recurring bills are shown as a reference and are not automatically subtracted from the plan, because users may already include them in category budgets. This avoids silently double-counting commitments.

## Not included in this stage
- Automatic salary recurrence or guaranteed income.
- Interest-aware debt payoff optimisation.
- Forecasts based on historical seasonality.
- Bank balance connectivity or statement reconciliation.
- Cross-device budget synchronisation.

Use synthetic data while device-level database, recovery, and backup testing remains outstanding.
