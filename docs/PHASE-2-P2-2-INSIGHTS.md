# P2-2 Insights screen

Phase 2 theme 1. Builds on P2-1 (`TrendsEngine`). See [PHASE-2-PLAN.md](./PHASE-2-PLAN.md).

- `TrendsStore.completedPeriods(in:)` reads the latest completed version of each period lineage into plain values. It is read-only and skips an entry whose stored answer is not a known answer.
- `InsightsView` shows counts for the last 3, 6 or 12 completed periods, by period and by commitment. Counts only: no percentages, scores or streaks.
- Reached from Past Accounts, once at least one completed account exists. With none, Past Accounts shows its own empty state and no Insights link.
- Empty state in the view explains that completed accounts are counted here.

Tests: `Tests/AccountTests/TrendsStoreTests.swift`.
