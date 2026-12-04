# P2-5 Coming up screen

Phase 2 theme 2. Builds on P2-4 (`ForecastEngine`). See [PHASE-2-PLAN.md](./PHASE-2-PLAN.md).

- `ForecastStore.forecast(today:accountingDay:in:)` reads stored commitments (schedule, recorded amount, category name) into `ForecastCommitment` values and runs the engine. Read-only.
- `ComingUpView` lists what is scheduled in the next three accounting periods (fixed horizon, owner decision 2026-12-04), grouped by period. A footer says it is scheduled, not predicted.
- Amounts are only those the user recorded. A "Hide amounts" toggle (stored in `forecastHideAmounts`, off by default) hides amounts and totals. Totals are per currency and never converted.
- Reached from the Account tab, above Past accounts.
- Widgets and Watch are unchanged and still show no amounts.

Tests: `Tests/AccountTests/ForecastStoreTests.swift`.
