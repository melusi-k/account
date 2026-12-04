# P2-3 Period comparison

Phase 2 theme 3 (historical comparisons). Builds on P2-1 and P2-2. See [PHASE-2-PLAN.md](./PHASE-2-PLAN.md).

- `PeriodComparisonEngine.compare(_:_:)` compares two completed periods (each the latest completed version of its lineage). Whichever order they are passed in, the one that starts first is the earlier period.
- Per commitment: same answer, answered differently, only in the later period, or only in the earlier period. Counts of each, and the answer counts of both periods.
- Counts and plain differences only: no percentages, scores or rankings (PRD-001 section 5).
- Reads values only, so completed snapshots stay immutable.
- `ComparisonView` is reached from Insights ("Compare two periods"). It needs at least two completed periods.

Tests: `Tests/AccountTests/PeriodComparisonTests.swift`.
