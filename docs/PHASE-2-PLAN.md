# Phase 2 plan: product expansion

Status: built as small PRs, one per item. Owner decision of 2026-12-03 ("2. Yes"): the "no forecasting" line in PRD-001 section 5 is lifted so Phase 2 can include planning and forecasting. Phase 2 follows Phase 1 (merged through Stage 5, main fa2429c). Nothing here implies sign-off of Phase 1; the owner closes the issues.

## Themes (from the owner-accepted recommendation)

1. Better monthly insights and trends.
2. Improved commitment planning and forecasting.
3. More useful historical comparisons.
4. Stronger recurring commitment management.
5. Refinements to the household financial overview.

## What stays out of scope

Everything else in PRD-001 section 5 still holds: no bank linking or transaction import, no budgeting, savings goals, debt plans or financial advice, no scores, streaks, badges, rankings or completion percentages, no sharing or collaboration, no bill payment or claim of tracking real money movement. No analytics or telemetry.

## Forecasting rules (this is what "allowed" means)

- A forecast shows only scheduled commitments: the due dates that the recurrence rules already produce, with the amount the user recorded on each commitment, in the currency recorded. It does not predict spending, infer amounts, extrapolate from history, or suggest targets.
- Amounts stay optional. A commitment with no amount shows as a date only. Totals appear only when amounts exist, and only per currency unless the existing converted-total rules apply, with the rate source labelled.
- Paused commitments and their pause intervals are respected. Ended commitments drop out after their end date.
- Forecast views are read-only and are never written into a monthly account or a completed snapshot. Completed snapshots stay immutable.
- All figures are computed on device from local data. No iCloud entitlement, no network call beyond the existing exchange-rate provider.
- Widgets and Watch keep showing no amounts.

## PR order

Each PR is small, reviewed on its own, and merged only when build-and-test, thread-sanitizer, review-rules and package-sideloadly-ipa are green at the exact head.

| # | PR | Theme | Content |
|---|----|-------|---------|
| P2-0 | Scope and plan | all | This document and the PRD-001 amendment. Docs only. |
| P2-1 | Trends engine | 1 | Pure domain code over completed snapshots: per period, per category and per commitment answer counts (kept, partly kept, not kept, unanswered). Counts and plain wording only, no percentages or scores. Tests. |
| P2-2 | Insights screen | 1 | Read-only Insights view reached from Past Accounts: last 3, 6 and 12 completed periods, each as counts. Empty states. Accessibility labels. UI tests. |
| P2-3 | Period comparison | 3 | Pure comparison of two completed periods (same commitment answered differently, added, ended) plus a comparison screen from Past Accounts. Uses the latest completed version of each period. |
| P2-4 | Forecast engine | 2 | Pure domain code: scheduled occurrences for the next N months from existing recurrence and pause rules, with recorded amounts grouped by currency. Boundary tests (month ends, fortnightly, leap day, accounting day). |
| P2-5 | Forecast screen | 2 | Read-only "Coming up" view: next 3 months grouped by month, labelled as scheduled, not predicted. Settings toggle to hide amounts. |
| P2-6 | Recurring management | 4 | Skip a single occurrence, end a recurring commitment from a date, and see its upcoming occurrences on the detail screen. Reuses the pause-interval model where it fits; any schema change ships with a migration and tests. |
| P2-7 | Overview refinements | 5 | Home overview: next due items, paused count, and this month's progress as counts. No percentages. |
| P2-8 | Phase 2 evidence | all | Acceptance criteria for P2-1 to P2-7, evidence table and tracker updates. |

The order puts read-only, pure-domain work first so the riskiest piece (any schema change in P2-6) lands after the screens that depend on it are proven.

## Product calls (decided 4 December 2026)

Decided by the owner's Instinct under the "2. Yes" and merge-when-ready instructions, and reported to the owner.

- P2-5: the forecast horizon is fixed at three accounting periods (the one containing today and the next two). It is not user-selectable. The "Hide amounts" toggle is on the Coming up screen itself (stored as `forecastHideAmounts`), not in Settings.
- P2-6: a skipped occurrence is only removed from the schedule. It is stored as a one-day pause interval, so no account state is created and no schema change or migration was needed.

## Delivery status

Acceptance criteria and evidence for each item are in [PHASE-2-ACCEPTANCE.md](./PHASE-2-ACCEPTANCE.md).

| # | PR | Status |
|---|----|--------|
| P2-0 | #66 | Merged |
| P2-1 | #67 | Merged |
| P2-2 | #68 | Merged |
| P2-3 | #69 | Merged |
| P2-4 | #70 | Merged |
| P2-5 | #71 | Merged |
| P2-6 | #72 | Merged |
| P2-7 | #73 | Merged |
| P2-8 | this PR | Evidence |
