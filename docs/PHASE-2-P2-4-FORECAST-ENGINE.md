# P2-4 Forecast engine

Phase 2 theme 2 (planning and forecasting). See [PHASE-2-PLAN.md](./PHASE-2-PLAN.md) for the forecasting rules.

- `ForecastEngine.forecast(commitments:today:accountingDay:periodCount:)` lists scheduled occurrences on or after today for the fixed 3-period horizon (owner decision 2026-12-04, via the P2-5 product call): the accounting period containing today and the next two.
- Dates come from the existing `CommitmentEligibilityEngine`, so recurrence, activation, end-date and pause rules match monthly accounts exactly. Monthly and yearly dates that do not exist in a month fall on the month end.
- Amounts are exactly those the user recorded. A commitment without an amount is a date only. Totals are sums of recorded amounts per currency, never converted, and exclude items without an amount.
- Nothing is predicted, inferred from history or suggested. Nothing is written to an account or a snapshot.

Tests: `Tests/AccountTests/ForecastEngineTests.swift`.
