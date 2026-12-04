# P2-1 Trends engine

Pure domain code for Phase 2 theme 1 (monthly insights and trends). See [PHASE-2-PLAN.md](./PHASE-2-PLAN.md).

- `TrendsEngine.summary(of:limit:)` takes completed periods as plain values and returns the most recent `limit` periods, newest first, with answer counts per period, per category and per commitment.
- Counts only: kept, partly kept, not kept. No percentages, scores, streaks or rankings (PRD-001 section 5).
- A period lineage is counted once, as its highest completed version, so an amended period never double counts.
- It reads values only and never touches stored accounts, so completed snapshots stay immutable.
- Loading snapshots into `TrendPeriod` values and the screen are P2-2.

Tests: `Tests/AccountTests/TrendsEngineTests.swift` (12 scenarios, Swift Testing).
