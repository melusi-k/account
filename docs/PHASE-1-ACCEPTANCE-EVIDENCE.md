# Phase 1 — Acceptance Evidence Tracker

**Baseline:** 62 approved scenarios from [Phase 1 Acceptance Criteria](./PRDS/PHASE-1-ACCEPTANCE-CRITERIA.md), owner-delegated approval dated 30 November 2026.  
**Delivery owner:** Product owner (Melusi).  
**Current stage:** Stage 1 — [Issue #16](https://github.com/melusi-k/account/issues/16).  
**Last reconciled:** 1 December 2026.

## Baseline evolution

The original 62 approved scenarios are Baseline v1.0 and remain the immutable historical reference. New discoveries are governed by [Acceptance Discovery and Baseline Evolution](./ACCEPTANCE-DISCOVERY.md). Proposed items are not approved scope and do not count as acceptance scenarios. Approved additions receive the next stable ID (currently AC-062 onward), require an explicit owner decision, and are reflected in both the current matrix and this tracker. Report progress separately against the original 62 and the current cumulative approved scope.


This tracker records evidence; it does not change the acceptance baseline.

- **Implementation status** means code is present and mapped to the scenario. It does not mean the behaviour passed.
- **Automated status** means a test exists and has passed on the exact reviewed commit. A test added but awaiting CI is explicitly partial/pending.
- **Acceptance status** means the complete scenario was exercised on the stated supported device/OS or documented manual environment and its result/evidence recorded.
- **Sign-off** requires explicit product-owner approval. It is never inferred from a green CI run, merged PR, or code presence.
- Use **Not assessed**, **In progress**, **Blocked**, **Pass**, or **Fail** with a short evidence reference. Do not use “Pass” without a reproducible test/evidence link.
- Platform-dependent scenarios must record exact device, OS version, configuration and test date. Persistence scenarios must include relaunch/interruption evidence.
- Where one criterion has multiple paths, record each path separately in the evidence notes or linked test report; do not hide a failing path behind an overall pass.
- AC-021 is represented by the two approved scenario rows AC-021a and AC-021b. The parent AC-021 is not counted as a separate scenario.

## Evidence rules

## Status summary

| Measure | Current value |
| --- | ---: |
| Approved scenario rows | 62 |
| Implementation mapped and assessed | 0 / 62 |
| Automated verification passed | 0 / 62 |
| Acceptance verified | 0 / 62 |
| Explicitly signed off | 0 / 62 |
| Partial regression coverage awaiting CI | AC-025, AC-026 |

The zero counts are deliberate: the repository has implementation and test code, but a criterion-level evidence audit has not yet established a pass. PR #21 adds targeted context-isolation regression coverage for AC-025/026; all four hosted checks passed on its exact head (cdbfd1c), but the PR remains unmerged and the tests prove only the guarded transaction cases, not the full acceptance scenarios. PR #22 adds fresh-ModelContext amendment-resume and completion-retry tests; all four hosted checks passed on its exact head (54136c8), but it also remains unmerged and does not prove force-quit/relaunch on a physical iPhone.

## Scenario register

| ID | Scenario (short description) | Implementation status | Automated verification | Acceptance result | Owner sign-off | Evidence |
| --- | --- | --- | --- | --- | --- | --- |
| AC-001 | During onboarding, choose a local monthly reminder time and leave the reminder explanation unconfirmed. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-002 | Affirmatively confirm the reminder explanation during onboarding. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-003 | Deny notification permission, then open reminder settings. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-004 | Decline iCloud backup during onboarding, then use core app features and inspect backup/deletion guidance. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-005 | Inspect categories on first launch, then save a commitment without a name, category or type and correct the fields. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-006 | Create a once-off commitment after its due date, testing a due date in the current open period, an earlier unanswered period, a completed period and a future period. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-007 | Create a recurring commitment with activation date different from first due date. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-008 | Enter a name identical or similar to an existing commitment and choose both warning outcomes in separate runs. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-009 | Save an amount that is blank, zero, and valid non-zero for the selected currency. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-010 | Edit and delete a commitment referenced by an unfinished account, including an edit that changes its name/amount and an edit that makes it ineligible for the period. Also inspect a completed account referencing the same commitment. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-011 | Rename a custom category, then delete it while active commitments still use it. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-012 | With accounting periods running from the first through the last calendar day, create weekly, fortnightly, monthly and yearly commitments with a first due date of 5 January 2027 (weekly/fortnightly) or 15 January 2027 (monthly/yearly). Verify the January occurrences and the next applicable occurrences in later periods. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-013 | Create monthly commitments anchored on 29, 30 and 31 January 2027, then inspect occurrences through April/May; repeat relevant cases in leap year 2028. Create a yearly commitment anchored on 29 February 2028 and inspect occurrences through 2032. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-014 | Create a weekly commitment anchored on Tuesday 5 January 2027. Pause it on Tuesday 12 January and resume it on Tuesday 26 January. Inspect the scheduled occurrences before, during and after the pause. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-015 | For a recurring commitment, record a pause from 12 January to 26 January 2027 and a second pause from 19 January to 2 February 2027. Then, in a separate case, pause a commitment on 12 January 2027 and permanently end it on 20 January while the pause is still open. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-016 | For a weekly commitment due 5, 12, 19 and 26 January 2027, pause it effective 12 January and resume it on 26 January. In a separate case, permanently end a recurring commitment after at least one eligible occurrence has happened in the current period. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-017 | Configure accounting day 1 and accounting day 25; inspect consecutive periods across January–April 2027. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-018 | Configure accounting days 29, 30 and 31; inspect consecutive periods across February 2027 (non-leap year) and February 2028 (leap year). | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-019 | Begin with accounting day 25 and an open period of 25 January–24 February 2027. On 5 February 2027, change the accounting day to 10; inspect the current period and subsequent periods. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-020 | Open a period with no eligible commitments, then create or activate a commitment that becomes eligible later in that same period. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-021a | Use an accounting period of 1–31 January 2027. (1) For a weekly commitment anchored on 5 January, pause from 12 January and resume on 26 January. (2) For a separate weekly commitment anchored on 5 January, permanently end it effective 20 January. (3) Create a once-off commitment on 15 January with a due date of 20 January. (4) On 18 January, edit another commitment's due date from 15 January to 5 February. Inspect the unfinished January account after each change. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-021b | Create multiple eligible commitments with different grouping and sort values. Change the user's selected grouping and sorting preferences, then inspect the monthly accounting walkthrough. Include commitments with equal values for the selected sort key. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-022 | Record kept, not kept and partly kept answers, with and without optional notes. After the app confirms an answer is saved, background or terminate the app before moving to the next commitment, then relaunch. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-023 | Mark a once-off commitment partly kept and choose carry forward in one run, close in another. Include a commitment with an optional amount and one without an amount. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-024 | Leave one or more accounting periods unanswered, then return later. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-025 | Complete an account, explicitly reopen it, make an amendment, leave the amendment unfinished, then complete it. | Not assessed | Partial context-isolation regression tests passed on PR #21 exact head; PR #21 remains unmerged; full criterion not established | Not run | Not signed off | [PR #21](https://github.com/melusi-k/account/pull/21) |
| AC-026 | Attempt to complete the same accounting version twice or repeat completion after an app interruption. | Not assessed | Partial regression tests added in PR #21; exact-head CI pending; full criterion not established | Not run | Not signed off | [PR #21](https://github.com/melusi-k/account/pull/21) |
| AC-027 | Complete an account with a fresh direct exchange rate, a cached rate whose provider-supplied effective timestamp is exactly 24 hours old, a cached rate just over 24 hours old, and a fresh-retrieval failure. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-028 | Complete an account where one or more amounts cannot be converted but others can. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-029 | Convert multiple line items where rounding each item differs from rounding only the final aggregate. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-030 | Change primary display currency after completing an account and inspect that completed account. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-031 | Inspect a completed conversion snapshot. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-032 | Enable backup, make several changes within 24 hours, then make no further changes. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-033 | Interrupt backup creation or corrupt a candidate snapshot before promotion. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-034 | Generate enough successful backups to exercise daily and weekly retention overlap and expiry, including a year boundary where ISO week-year differs from calendar year. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-035 | Restore a valid compatible archive using Replace when local data already exists. Test successful replacement, archive validation failure, safety-snapshot failure and interruption during replacement. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-036 | Merge an archive containing new IDs, same-ID conflicts, similar names with different IDs, conflicting account periods, commitment-linked historical answers and imported settings. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-037 | Restore an encrypted archive using the correct password, incorrect password, a recovery key when one was created, and a recovery-key attempt when none was created. Also verify an explicitly unencrypted archive. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-038 | Inspect home-screen widget while iPhone is unlocked, locked and immediately after reboot before first unlock. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-039 | Inspect Watch app, complication and Smart Stack in visible and privacy-redacted Always-On/locked configurations. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-040 | Verify Live Activity privacy and availability across independent states: (a) in-app Live Activities disabled; (b) activity manually dismissed during an active session; (c) active session backgrounded; and (d) activity ended at the eight-hour system limit before the user resumes in-app accounting. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-041 | Background the app from each primary screen with optional app lock both on and off. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-042 | Disconnect iPhone from Watch or make refresh unavailable, then inspect Watch data and request manual refresh. Repeat after a long offline interval. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-043 | Complete add, edit, monthly account, history and settings journeys using VoiceOver, including validation errors, empty states, progress updates and modal dismissal. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-044 | Increase Dynamic Type to the largest supported accessibility sizes and use longer names/notes. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-045 | Exercise light/dark appearance, increased contrast, Reduce Motion and system text/colour settings. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-046 | Enable app lock and exercise immediate, one-minute and five-minute lock timings, including authentication fallback. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-047 | Force-quit and relaunch at defined points before and after answer-save confirmation, during an unfinished account, and during local persistence operations. Repeat core journeys without network access. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-048 | Search by name and apply category, commitment type and status filters; switch category grouping off and change sort order. Include equal values for the selected sort key. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-049 | Create weekly and fortnightly commitments with multiple occurrences in one accounting period, including a period partly paused. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-050 | Inspect period labels for a non-first accounting day and a month-end-adjusted boundary. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-051 | Complete onboarding and use the app without enabling the optional mid-month “anything new to record?” nudge. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-052 | Use each supported widget quick action to pause and resume a recurring commitment, including a state where the action is no longer valid because the underlying record changed. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-053 | Disconnect the Watch from its iPhone, inspect cached commitments, request refresh, then reconnect after the iPhone data has changed. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-054 | Exercise three independent Live Activity lifecycle paths: (a) complete a monthly-account session; (b) manually dismiss an activity, then explicitly re-enable Live Activities while that same session is still active; and (c) leave a session incomplete until the eight-hour system active-duration limit is reached. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-055 | Inspect Live Activity settings when enabled, disabled in account, unavailable in iOS, and not currently running. Tap the illustrative preview. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-056 | Re-run the AC-046 app-lock timeout and authentication cases after relaunch and after changing the timeout in Settings. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-057 | Build and run the app and Watch companion on the selected latest and immediately preceding major iOS/watchOS releases. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-058 | Inspect all primary controls and common actions on iPhone and Watch at standard and accessibility display settings. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-059 | Inspect primary screens around notches, Dynamic Island, home indicator, Watch rounded display and system bars. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-060 | Populate widgets, Watch lists and Smart Stack with more eligible commitments or longer names than the presentation can display. | Not assessed | Not assessed | Not run | Not signed off | — |
| AC-061 | Inspect the MVP for profile switching, multiple household/business spaces, invitations, collaboration and sharing controls. | Not assessed | Not assessed | Not run | Not signed off | — |

## Evidence record template

For each scenario, record:
- Result: Pass / Fail / Blocked / Not run
- Test type: automated / manual / platform
- Exact commit SHA or build identifier
- Test file and test name, or manual test procedure
- Device and OS version (where applicable)
- Preconditions, steps and observed result
- Evidence link (CI run, log, screenshot/video, test report)
- Defect/issue link for failures
- Tester and date
- Product-owner sign-off reference and date (only after explicit approval)

## Immediate evidence work

1. Review PRs #21 and #22 for merge readiness after reconciling their base branches with current main; both have four green exact-head hosted checks, including IPA packaging.
2. Expand AC-025/026 tests to cover the complete reopen/resume/complete/failure/idempotency lifecycle, not only context isolation and fresh-context recovery.
3. Map existing domain and store tests to relevant AC rows, then identify untested paths.
4. Run app termination/relaunch and recovery checks on a real iPhone.
5. Record every remaining criterion as tested, blocked with reason, or not run. Do not infer completion from the existence of source files or test cases.

**Release gate:** No Phase 1 sign-off or release readiness claim until all in-scope criteria have evidence, conditional platform gates are resolved, known limitations are recorded and the product owner explicitly signs off.