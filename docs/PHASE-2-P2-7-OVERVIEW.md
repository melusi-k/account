# P2-7 Overview refinements

Phase 2 theme 5. See [PHASE-2-PLAN.md](./PHASE-2-PLAN.md). Builds on P2-4 (`ForecastStore`) and P2-6 (`RecurringOccurrences`).

An "Overview" section sits at the top of the Commitments list. It is hidden while the list is empty or searched or filtered.

- **Active**: commitments that have not ended.
- **Paused**: active commitments with a pause covering today. A one-day pause that skips one occurrence (P2-6) is not a pause. Shown only when above zero.
- **This period**: the period label, how many commitments are due in it, and how many are answered (plain counts). A completed account says so.
- **Next due**: the next three scheduled items from today, soonest first. Each is one accessibility element ("Next due, name, date").

Counts and dates only. No amounts, no percentages, no scores, no streaks. The overview is read-only: `OverviewStore.summary(today:accountingDay:in:)` writes nothing. Widgets and Watch are unchanged and still show no amounts.

Tests: `Tests/AccountTests/OverviewStoreTests.swift`.
