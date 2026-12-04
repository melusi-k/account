# Phase 2 acceptance criteria and evidence

Refs [Issue #18](https://github.com/melusi-k/account/issues/18). Scope and rules: [PHASE-2-PLAN.md](./PHASE-2-PLAN.md). Owner decision of 3 December 2026 ("2. Yes") lifted the "no forecasting" line so Phase 2 can include planning and forecasting.

These criteria are Phase 2 only. They use their own IDs (P2-AC-nn) and do not change the 62 Phase 1 scenarios or their counts (AC-001 to AC-062 are untouched).

## How to read the evidence

- **Automated** means the named tests exist and the four required checks (build-and-test, thread-sanitizer, review-rules, package-sideloadly-ipa) were green on the exact head that was merged. Those checks run the whole unit suite, so a green head means the tests below passed.
- Per the owner's 3 December 2026 instruction (`phonemsg-01M8X66PMDPN4PMJZXS760H4X7`), automated assertion evidence counts as the pass. It is labelled **owner-accepted automated**. It is never described as device-verified.
- No Phase 2 screen has a UI test or a physical-device or VoiceOver pass. A screen is marked **view not exercised** where only the engine or store beneath it is asserted.
- **Sign-off** is the owner's alone. Nothing here is signed off, and no issue is closed by this document.
- Main-commit runs are listed separately. A run cancelled by a newer push to main is superseded, not a failure.

## Criteria and evidence

| ID | Item | Criterion | Tests | PR, merge commit | Status |
|----|------|-----------|-------|------------------|--------|
| P2-AC-01 | P2-1 | Trends count answers per completed period, per category and per commitment, newest period first, within a requested limit. Counts only: no percentages, scores or streaks. A period with no entries still appears with zero counts. | `TrendsEngineTests` (12) | #67, b62c647 | Owner-accepted automated |
| P2-AC-02 | P2-1 | An amended period counts once, as its highest version. A renamed commitment shows its most recent name. | `anAmendedPeriodCountsOnceAsItsHighestVersion`, `aRenamedCommitmentShowsItsMostRecentName` | #67, b62c647 | Owner-accepted automated |
| P2-AC-03 | P2-1 | The store reads the latest completed version of each period, skips an unknown stored answer instead of guessing, and never changes stored records. | `TrendsStoreTests` (4) | #67, b62c647 | Owner-accepted automated |
| P2-AC-04 | P2-2 | Insights, reached from Past accounts, shows the last 3, 6 or 12 completed periods as counts, with empty states. | Engine and store: P2-AC-01 to P2-AC-03 | #68, 753e243 | Implemented. View not exercised |
| P2-AC-05 | P2-3 | Two completed periods compare as: same answer, changed answer, only in the earlier period, only in the later period. Order of arguments does not change the result. Counts only. | `PeriodComparisonTests` (10) | #69, 1d269f6 | Owner-accepted automated (engine). View not exercised |
| P2-AC-06 | P2-4 | The forecast covers three accounting periods from today. It shows only scheduled occurrences from today on, honours pauses, end dates, month-end clamping, leap day, fortnightly anchors and the accounting day, and sums recorded amounts per currency with no conversion. A commitment with no amount is a date only. | `ForecastEngineTests` (15) | #70, 1003ffc | Owner-accepted automated |
| P2-AC-07 | P2-5 | Coming up reads stored commitments into the forecast, uses the category name and the recorded amount, leaves out an ended commitment, and changes nothing stored. Amounts and totals can be hidden. It says scheduled, not predicted. | `ForecastStoreTests` (5) | #71, 6e77f8a | Owner-accepted automated (store). View and toggle not exercised |
| P2-AC-08 | P2-6 | One occurrence of a recurring commitment can be skipped and restored. A skip is stored as a one-day pause, changes nothing else, is repeatable without effect, and is refused for a past date, a date that is not an occurrence, or a once-off. An unfinished account drops and regains its entry in the same transaction. No schema change. | `RecurringManagementTests` (11) | #72, 0e8fabb | Owner-accepted automated (store). Detail view not exercised |
| P2-AC-09 | P2-7 | The overview shows the active count, the paused count (a single skipped occurrence is not a pause), this period's due and answered counts, and the next three scheduled items. No amounts and no percentages. | `OverviewStoreTests` (10) | #73, 4377cc5 | Owner-accepted automated |
| P2-AC-10 | all | Phase 2 reads are read-only: loading trends, forecast or overview writes no record. Completed snapshots stay immutable. Widgets and Watch show no amounts. | `loadingNeverChangesStoredRecords`, `forecastingNeverChangesStoredRecords`, `loadingTheOverviewChangesNothing` | #67, #71, #73 | Owner-accepted automated for the stores. Widgets and Watch unchanged by Phase 2 |

## Main-commit runs seen

| Main commit | Run | Result |
|-------------|-----|--------|
| 6fa43be (#66) | 47292754876 | Superseded by a newer push. review-rules green, the rest cancelled |
| b62c647 (#67) | 47292822555 | All four green |
| 753e243 (#68) | 47296429108 | All four green |
| 1d269f6 (#69) | 47300859270 | Superseded by a newer push. review-rules green, the rest cancelled |
| 1003ffc (#70) | 47300939162 | All four green |
| 0e8fabb (#72) | 47306439526 | Superseded by a newer push. review-rules green, the rest cancelled |
| 6e77f8a (#71) | 47307646316 | Red once: build-and-test failed on `AppLockUITests.testSettingsOffersAppLockAndTimeout` (Settings App lock switch still read 0 after the tap, `AppLockUITests.swift:119`; a 20 minute job on a starved runner; Phase 2 does not touch that screen). Re-run of the failed job with no code change: all four green. Treated as runner starvation, not a code fix |
| 4377cc5 (#73) | pending | In progress when this was written. Not counted as passed |

## Status note

- #73 (P2-7) was merged at its exact head 87a7e4d with all four required checks green. The main run for its merge commit 4377cc5 was in progress when this was written. Check the Actions page before treating Phase 2 as verified on main.
- The one red seen on main (6e77f8a) was a UI-test tap on the Settings App lock switch that did not register on a starved runner. No test was changed, retried inside a test, or loosened; the unchanged re-run passed.
- Not verified, and not claimed: any physical-device behaviour, VoiceOver on the new screens, and the visual layout of Insights, Comparison, Coming up, the Next occurrences section and the Overview.
