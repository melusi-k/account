# Phase 1 — Acceptance Criteria and Edge-Case Matrix

**Status:** Initial product-validation draft — proposed scenarios derived from PRD-001; not yet owner-approved as a complete acceptance baseline and not yet mapped to implementation tests.
**Source of truth:** [PRD-001](./PRD-001-commitments-and-monthly-account.md), including owner decisions 1–100.
**Purpose:** Turn agreed product behaviour into observable pass/fail scenarios before implementation. This document does not authorise implementation or constitute Phase 1 sign-off.

## How to use this matrix

- Each scenario is a proposed acceptance criterion. Product review must confirm wording, expected outcomes and coverage.
- Normative statements describe expected product behaviour; they are not evidence that the behaviour has been implemented or technically validated.
- Dates in scenarios are local civil dates in the user's configured calendar/time zone unless a scenario explicitly tests a time-zone transition.
- Every persisted historical record must be checked after relaunch, not merely while the current screen remains open.
- Record the eventual automated test, manual test, supported OS/device and evidence link against each scenario during implementation planning.
- Where a scenario depends on an Apple platform capability, mark it **platform validation required** until proven on the actual minimum supported OS versions and devices.

## A. Onboarding, setup and permissions

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-001 | PRD §4; Decisions 24–25, 90–91 | During onboarding, choose a local monthly reminder time and leave the reminder explanation unconfirmed. | The selected local time is saved and can later be changed in Settings. The default-on preference may remain enabled, but iOS notification permission is not requested and no notification is scheduled. User can finish onboarding and record commitments. |
| AC-002 | PRD §4; Decisions 24–25, 90 | Affirmatively confirm the reminder explanation during onboarding. | The app requests iOS notification permission immediately after confirmation. Scheduling occurs only if permission is granted and uses the selected local reminder time. |
| AC-003 | Decisions 25–26, 90 | Deny notification permission, then open reminder settings. | Reminder preference remains visible; status explains that reminders are unavailable and provides the iOS Settings path. No notifications are scheduled while permission is denied; no persistent in-app reminder is substituted. |
| AC-004 | Decisions 33–35, 91, 93 | Decline iCloud backup during onboarding, then use core app features and inspect backup/deletion guidance. | No backup is created; local use and explicit export remain available. The user is told what iCloud backup stores and that deleting the app without a usable backup/export may cause data loss. Backup can be enabled later through an explained, affirmative opt-in. |

## B. Commitment creation, validation and lifecycle

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-005 | PRD §4; Decisions 5, 78 | Inspect categories on first launch, then save a commitment without a name, category or type and correct the fields. | The four starter categories are household, car, groceries and financial; users can add their own categories. Invalid save is blocked, entered values are retained, and the user can correct the form without re-entering valid data. |
| AC-006 | Decisions 9, 78, 80; owner-approved backdating rule (2026-11-30) | Create a once-off commitment after its due date, testing a due date in the current open period, an earlier unanswered period, a completed period and a future period. | Eligibility is determined by the due date's accounting period, not the creation date. Save commitments whose due dates fall in the current open period, an earlier unanswered period or a future period; make them available for accounting in the period containing the due date (when that period is open/available). If the due date belongs to an already completed period, block creation and explain that the period has been completed. Never move the commitment silently into a later period, rewrite a completed account, or automatically reopen a completed account. |
| AC-007 | Decisions 9, 78 | Create a recurring commitment with activation date different from first due date. | Both dates are stored independently; recurrence is anchored to first due date and eligibility also respects activation date. |
| AC-008 | Decision 79 | Enter a name identical or similar to an existing commitment and choose both warning outcomes in separate runs. | A possible-duplicate warning is shown. Continue creates a distinct record; cancel creates no record. No automatic merge occurs. |
| AC-009 | Decisions 1, 81 | Save an amount that is blank, zero, and valid non-zero for the selected currency. | Blank remains absent, zero is preserved as an explicit amount, and valid non-zero amount is stored using that currency's supported precision. Invalid precision is rejected without losing input. |
| AC-010 | Decisions 17–18, 27; owner-approved unfinished-account edit rule (2026-11-30) | Edit and delete a commitment referenced by an unfinished account, including an edit that changes its name/amount and an edit that makes it ineligible for the period. Also inspect a completed account referencing the same commitment. | Edits to a commitment that remains eligible update its displayed details in the unfinished account immediately; any answer and note already recorded remain attached and are not reset. If an edit changes eligibility so the commitment no longer belongs in that period, remove it from the unfinished account. Deleting a commitment removes it from the active list and unfinished accounting periods. Completed account snapshots, answers, notes and recorded commitment details remain unchanged and inspectable. Deletion requires explicit warning and confirmation. |
| AC-011 | Decision 82 | Rename a custom category, then delete it while active commitments still use it. | Historical accounts retain the original category label. Deletion is blocked until active commitments are explicitly reassigned; no silent default-category migration occurs. |

## C. Recurrence, pause and calendar rules

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-012 | Decisions 7, 9–14, 85; CR-03 | With accounting periods running from the first through the last calendar day, create weekly, fortnightly, monthly and yearly commitments with a first due date of 5 January 2027 (weekly/fortnightly) or 15 January 2027 (monthly/yearly). Verify the January occurrences and the next applicable occurrences in later periods. | Occurrences remain anchored to the stored first-due date and respect the activation date. Expected occurrences: weekly — 5, 12, 19 and 26 January 2027, then 2, 9, 16 and 23 February; fortnightly — 5 and 19 January, then 2 and 16 February; monthly — 15 January, then 15 February; yearly — 15 January 2027, then 15 January 2028. Only occurrences falling within the accounting period while the commitment is active and not paused are eligible; no occurrence outside the period is counted. Each commitment receives one overall answer per accounting period, not one answer per occurrence. The period amount is the sum of the per-occurrence amounts for all eligible occurrences in that period. Verify that activation dates and pause intervals exclude only ineligible occurrences and do not shift the original recurrence anchor. |
| AC-013 | Decisions 14, 85; owner-approved month-end/leap-year rule (2026-11-30) | Create monthly commitments anchored on 29, 30 and 31 January 2027, then inspect occurrences through April/May; repeat relevant cases in leap year 2028. Create a yearly commitment anchored on 29 February 2028 and inspect occurrences through 2032. | Calculate each occurrence independently from the original day-of-month anchor, clamping only that target month to its last valid day; never calculate from the previously adjusted occurrence. Expected monthly examples: 29 Jan 2027 → 28 Feb → 29 Mar → 29 Apr; 30 Jan 2027 → 28 Feb → 30 Mar → 30 Apr; 31 Jan 2027 → 28 Feb → 31 Mar → 30 Apr → 31 May. In leap year 2028: 29 Jan → 29 Feb → 29 Mar; 30 Jan → 29 Feb → 30 Mar; 31 Jan → 29 Feb → 31 Mar → 30 Apr. For a yearly 29 February 2028 anchor, expected dates are 29 Feb 2028, 28 Feb 2029, 28 Feb 2030, 28 Feb 2031 and 29 Feb 2032. The original anchor remains unchanged; short-month adjustment applies only to that occurrence, with no drift, duplicate or skipped occurrences. The actual adjusted occurrence date determines accounting-period eligibility. |
| AC-014 | Decisions 12–14; PRD §4; owner-approved pause/resume boundary rule (2026-11-30) | Create a weekly commitment anchored on Tuesday 5 January 2027. Pause it on Tuesday 12 January and resume it on Tuesday 26 January. Inspect the scheduled occurrences before, during and after the pause. | The pause start date is inclusive: the 12 January occurrence is skipped. The pause interval ends exclusively on the resume date, so the commitment is active again and the 26 January occurrence is eligible. The 19 January occurrence is skipped. The next occurrence remains Tuesday 2 February; skipped occurrences are not carried forward or marked missed, and the original weekly cadence/anchor is never shifted. |
| AC-015 | PRD §4 pause history | Create overlapping pause intervals and then end a commitment while a pause is open. | Overlapping intervals are consolidated without double counting. Ending closes the open pause at the effective end date; no later occurrences become eligible. |
| AC-016 | Decisions 11, 13, 17, 27 | End or pause a recurring commitment after an eligible occurrence has happened in the current period. | The commitment remains eligible for that period when at least one scheduled occurrence fell while active. Future eligibility follows end/pause dates; completed snapshots are not recalculated. |

## D. Accounting-period boundaries and eligibility

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-017 | Decision 2; CR-04 | Configure accounting day 1 and a non-first day (for example, 25); inspect consecutive periods. | Periods are continuous and non-overlapping. Start is inclusive; next period starts the day after the prior period ends. Labels use the inclusive date range. |
| AC-018 | CR-04; Decision 85 | Configure accounting day 29, 30 and 31 and cross February in leap and non-leap years. | If the selected day does not exist, use that month's last valid day. The next period starts on the adjusted date; no gap or overlap is introduced and the selected anchor is preserved. |
| AC-019 | Decision 15 | Change accounting day during an open period. | Current period completes under its original boundary. The new accounting day takes effect from the next period. Completed historical accounts are not recalculated. |
| AC-020 | Decisions 10–14, 80, 88–89 | Open a period with no eligible commitments, then create or activate a commitment that becomes eligible later in that same period. | Initially, no empty account/session/Live Activity or reminder is created. When a commitment becomes eligible, accounting becomes available; no retroactive reminder or invented answer is created. User explicitly begins the session. |
| AC-021 | Decisions 10–14, 80, 86 | Create, edit, pause, resume and end commitments at the beginning, middle and end of a period. | The eligible set is deterministic from due occurrences, active dates and pause intervals. Monthly walkthrough order follows the selected list grouping and sorting preference. |

## E. Monthly-account workflow and immutable history

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-022 | Decisions 4, 8, 87 | Record kept, not kept and partly kept answers, with and without optional notes. Leave the app between answers and relaunch. | Each answer is saved immediately. The unfinished account resumes at its previous position; answers remain editable until completion. |
| AC-023 | Decisions 6, 27 | Mark a once-off commitment partly kept and choose carry forward in one run, close in another. | The app asks explicitly. Carry forward creates a new active commitment after confirming remaining details; close removes it from the active list. The completed period's answer remains immutable. |
| AC-024 | Decision 16 | Leave one or more accounting periods unanswered, then return later. | Each missed period remains available as unanswered and can be completed later. The app does not fabricate answers, mark them not kept or silently skip them. |
| AC-025 | Decision 27; CR-08 | Complete an account, explicitly reopen it, make an amendment, leave the amendment unfinished, then complete it. | Reopening creates a separate working version. Original completed version remains immutable and authoritative until the amendment is completed. Completed versions, timestamps and field-level before/after history are inspectable; latest completed version is shown by default. |
| AC-026 | Decisions 27, 87 | Attempt to complete the same accounting version twice or repeat completion after an app interruption. | No duplicate completion is created by retry. A deliberate completed amendment creates a distinct immutable version with traceable history. |

## F. Currency conversion and totals

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-027 | Decisions 19–23, 92, 98 | Complete an account with a fresh direct exchange rate, a cached rate with effective timestamp under 24 hours, and a cached rate older than 24 hours. | Fresh rate is preferred. Eligible cached rate may be used only when its provider-supplied effective timestamp is no more than 24 hours old at completion. Older rates are excluded; no stale fallback is presented as current. |
| AC-028 | Decision 98 | Complete an account where one or more amounts cannot be converted but others can. | Completion is not blocked. Converted total is labelled partial, included/excluded counts are shown, and excluded original-currency amounts and reasons are inspectable. If none convert, total is unavailable, not zero or complete. |
| AC-029 | Decision 98 | Convert multiple line items where rounding each item differs from rounding only the final aggregate. | Use decimal arithmetic and target-currency minor-unit precision. Round each converted line before summing; displayed total reconciles exactly with displayed converted lines. |
| AC-030 | Decisions 20, 21, 98 | Change primary display currency after completing an account and inspect that completed account. | Completed account retains its original conversion snapshot and total. Changing the current primary currency does not recalculate historical completed accounts. |
| AC-031 | Decisions 98–99 | Inspect a completed conversion snapshot. | Original amount/currency, converted amount/target currency, every rate leg, provider, effective timestamp, retrieval timestamp, fresh/cached marker and exclusions/reasons are available. |

## G. Backup and archive recovery

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-032 | Decisions 34–35, 93; CR-09 | Enable backup, make several changes within 24 hours, then make no further changes. | Changes coalesce into a pending snapshot; no more than one successful automatic backup occurs in a rolling 24-hour window. No unchanged duplicate snapshot is created. |
| AC-033 | Decision 93 | Interrupt backup creation or corrupt a candidate snapshot before promotion. | Invalid/incomplete candidate is not promoted. Last known-good backup and all local data remain intact; failure does not consume the successful-backup limit. |
| AC-034 | Decision 93 | Generate enough successful backups to exercise daily and weekly retention overlap and expiry. | Seven most recent successful daily snapshots and latest successful snapshot from each of four most recent completed ISO weeks are retained. A snapshot qualifying for both is stored once; expiry occurs only outside all retention roles. |
| AC-035 | Decisions 28–32; CR-10 | Restore a valid archive using Replace when local data already exists. | Preview and explicit confirmation occur first. A recoverable safety snapshot is created. Restore is atomic; on failure the original local dataset is restored with no partial replacement. |
| AC-036 | Decisions 28–32, 97; CR-10 | Merge an archive containing new IDs, same-ID conflicts, similar names with different IDs, conflicting account periods and imported settings. | Stable IDs are matched first. Non-conflicting records import. Same-ID divergent content is sent to explicit user review and never silently overwrites local content. Similar-name/different-ID records can be imported as a separate record or skipped; they never replace the local record on name alone. Histories are not silently overwritten or merged. Local settings win by default; imported preferences are separately reviewable. Both success and failure preserve valid relationships and all-or-nothing behaviour. |
| AC-037 | Decision 32 | Restore an encrypted archive with correct password, incorrect password and optional recovery key. | Correct credential restores; incorrect credential does not alter local data; recovery key works only when user previously created it. No silent encryption downgrade or bypass occurs. |

## H. Widgets, Apple Watch, Live Activities and privacy

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-038 | Decisions 41–46, 94, 99; CR-12 | Inspect home-screen widget while iPhone is unlocked, locked and immediately after reboot before first unlock. | Widget never displays amounts or notes. A neutral placeholder is shown while locked using the validated WidgetKit Data Protection/entitlement mechanism; if protection cannot be established, fail closed. **Platform validation required.** |
| AC-039 | Decisions 47–59, 99; CR-12 | Inspect Watch app, complication and Smart Stack in visible and privacy-redacted Always-On/locked configurations. | Watch app never displays amounts or notes; locked-state behaviour is validated and not overpromised. Complication/Smart Stack redaction follows watchOS and user Hide Sensitive Complications settings. **Platform validation required.** |
| AC-040 | Decisions 60–77, 99; CR-01, CR-12 | Verify Live Activity privacy and availability across independent states: (a) in-app Live Activities disabled; (b) activity manually dismissed during an active session; (c) active session backgrounded; and (d) activity ended at the eight-hour system limit before the user resumes in-app accounting. | At most one session activity exists. Whenever shown, it contains only period label, status and progress; never commitment names, amounts or notes. Disabled and manually dismissed activities are not recreated unless the user explicitly re-enables the feature during the active session. Backgrounding does not interrupt the session. System expiry does not block in-app accounting or trigger automatic recreation. Locked/Always-On appearance is not promised beyond iOS controls. **Platform validation required.** |
| AC-041 | Decisions 38, 99; CR-12 | Background the app from each primary screen with optional app lock both on and off. | App switcher snapshot is replaced/obscured by an app-enforced neutral privacy screen. No commitment names, amounts or notes appear. |
| AC-042 | Decisions 49–56 | Disconnect iPhone from Watch or make refresh unavailable, then inspect Watch data and request manual refresh. | Watch remains view-only, shows cached information with a clear potentially-out-of-date indication, and refreshes when platform conditions permit. Complication refresh is not promised to be immediate. |

## I. Accessibility, interaction and resilience

| ID | Traceability | Scenario / action | Expected result |
| --- | --- | --- | --- |
| AC-043 | PRD §3, §8; platform validation | Complete add, edit, monthly account, history and settings journeys using VoiceOver. | Controls have meaningful accessible names, roles, values and logical focus order. Status and validation feedback are announced; no essential information is conveyed by colour alone. |
| AC-044 | PRD §3, §8; platform validation | Increase Dynamic Type to the largest supported accessibility sizes and use longer names/notes. | Primary tasks remain operable; content does not clip or become unreachable. Scrolling/reflow is provided where required. |
| AC-045 | PRD §8; platform validation | Exercise light/dark appearance, increased contrast, Reduce Motion and system text/colour settings. | Semantic colours remain legible, states are distinguishable without colour alone, and non-essential motion respects Reduce Motion. |
| AC-046 | Decisions 36–38 | Enable app lock and exercise immediate, one-minute and five-minute lock timings, including authentication fallback. | Lock timing matches the selected setting; system biometric/passcode flow is used; no custom app passcode is introduced. App-switcher privacy remains active even when app lock is off. |
| AC-047 | PRD §§4, 8–10 | Force-quit, relaunch, interrupt persistence operations and run without network access. | Local commitment/account data remains available offline; saved answers and immutable history are not lost or corrupted. Network-dependent exchange rates/backup show explicit unavailable states and do not fabricate success. |

## Additional interaction and platform scenarios


| AC-048 | Decisions 83–84 | Search by name and apply category, commitment type and status filters; switch category grouping off and change sort order. | Search and filters locate the correct records without changing eligibility. Category grouping is on by default; alphabetical, due-date and recently-added sorting are available. Equal-sort tie-break behaviour remains a documented design decision before implementation. |
| AC-049 | Decisions 1, 7–8, 19, 98; CR-03 | Create weekly and fortnightly commitments with multiple occurrences in one accounting period, including a period partly paused. | Entered amount is per scheduled occurrence. Period amount sums only eligible occurrences while active and not paused; no proration or paused occurrence is included. One overall accounting answer is recorded for the period. |
| AC-050 | CR-04; Decision 2 | Inspect period labels for a non-first accounting day and a month-end-adjusted boundary. | Labels show the inclusive start and end dates (for example, “31 Jan – 27 Feb”); adjacent periods remain continuous and non-overlapping. |
| AC-051 | Decisions 3, 91 | Complete onboarding and use the app without enabling the optional mid-month “anything new to record?” nudge. | The mid-month nudge is off by default and does not appear unless the user explicitly enables it. The monthly accounting reminder remains a separate preference and permission flow. |
| AC-052 | Decisions 41–46, 94 | Use each supported widget quick action to pause and resume a recurring commitment, including a state where the action is no longer valid because the underlying record changed. | Actions use authoritative commitment state and the same effective-date/history rules as the app. Required confirmation is not bypassed. A stale or conflicting action fails safely, refreshes the widget state and does not alter completed history. Exact action set and confirmation UX remain design gates. |
| AC-053 | Decisions 49–50 | Disconnect the Watch from its iPhone, inspect cached commitments, request refresh, then reconnect. | Cached information remains view-only and is identified as potentially out of date. Manual/automatic refresh updates it when platform conditions allow; failed refresh does not erase the last usable cache. |
| AC-054 | Decisions 60–77, 95, 100; CR-01 | Exercise three independent Live Activity lifecycle paths: (a) complete a monthly-account session; (b) manually dismiss an activity, then explicitly re-enable Live Activities while that same session is still active; and (c) leave a session incomplete until the eight-hour system active-duration limit is reached. | (a) Completion updates the final status/progress, ends the activity, removes it from Dynamic Island and dismisses its Lock Screen presentation after 15 minutes (Decision 100). (b) Manual dismissal is respected until the user explicitly re-enables the feature, which starts one activity with the latest progress. (c) System expiry ends the activity without blocking in-app accounting or automatically recreating it in the same session. Verify the 15-minute timing on every supported minimum OS version and real devices; accounting remains usable independently. |
| AC-055 | Decisions 73–77 | Inspect Live Activity settings when enabled, disabled in account, unavailable in iOS, and not currently running. Tap the illustrative preview. | Preview remains visible and clearly illustrative; status explains the actual availability cause. Tapping opens an explanation and provides direct iOS Settings navigation where supported, otherwise manual steps. Preview never starts an activity or uses real commitment data. |
| AC-056 | Decisions 36–38 | Enable app lock and test immediate, one-minute and five-minute lock timing, including biometric failure/unavailability. | App locks according to the selected timeout and uses system authentication with device-passcode fallback. No custom app passcode or custom failed-attempt policy is introduced. App-switcher privacy applies even when app lock is disabled. |
| AC-057 | Decision 96; CR-02 | Build and run the app and Watch companion on the selected latest and immediately preceding major iOS/watchOS releases. | Concrete deployment targets are recorded. Each required feature is individually verified on its supported OS/device combinations; unsupported capabilities are documented and the app remains usable without optional platform surfaces. |
| AC-058 | PRD §3, §8; interaction/accessibility specification | Inspect all primary controls and common actions on iPhone and Watch at standard and accessibility display settings. | Interactive targets meet the agreed minimum target size (44 × 44 pt where applicable) or have a documented platform-appropriate exception; hit areas do not overlap or cause accidental actions. |
| AC-059 | PRD §8; interaction/accessibility specification | Inspect primary screens around notches, Dynamic Island, home indicator, Watch rounded display and system bars. | Content and controls respect safe areas and system chrome; scrolling content remains reachable and no critical action is obscured. |
| AC-060 | Decisions 41–59; interaction/accessibility specification | Populate widgets, Watch lists and Smart Stack with more eligible commitments or longer names than the presentation can display. | Overflow and truncation follow a documented, consistent priority/order rule; no commitment is silently represented as accounted for or omitted from the underlying total. Exact visible-item count and overflow affordance remain a design decision. |
| AC-061 | Decisions 39–40 | Inspect the MVP for profile switching, multiple household/business spaces, invitations, collaboration and sharing controls. | The MVP presents one private user profile, one commitment list and one monthly account per installation. No sharing, invitations, collaborative lists or shared access are available. |

## J. Product and platform release evidence

Before Phase 1 sign-off, the team must attach evidence for:

1. **Traceability:** every normative PRD behaviour maps to one or more acceptance scenarios; every scenario maps to a planned test or documented reason it is manual.
2. **Decision reconciliation:** all owner decisions 1–99 are represented accurately, with no contradictory primary requirement or stale privacy/backup/currency language.
3. **Calendar correctness:** deterministic tests cover month-end, leap-year, time-zone/DST transitions, chosen accounting-day changes, recurrence anchors and pause intervals.
4. **Data integrity:** persistence, interruption, migration, archive Replace/Merge rollback, immutable versions and backup retention are tested.
5. **Financial correctness:** currency metadata, provider reliability, timestamps, direct/cross-rate paths, decimal arithmetic, rounding and partial totals are independently verified.
6. **Apple platform feasibility:** selected minimum iOS/watchOS versions and each required widget, Watch, Live Activity, notification, authentication, privacy and background capability are verified on supported OS/device combinations.
7. **Accessibility and design:** VoiceOver, Dynamic Type, contrast, hit targets, safe areas, navigation, loading/empty/error states and Reduce Motion are reviewed against the interaction specification.
8. **Release evidence:** test results, known limitations, unresolved risks and explicit product-owner sign-off are recorded. Passing this document alone does not authorise implementation or release.

## Open questions intentionally not decided by this draft

The following require product or technical resolution before they can become final pass/fail criteria:

- Exact ordering when two commitments have the same selected sort value and the deterministic tie-break rule.
- Exact similarity threshold and matching method for possible-duplicate warnings.
- Complete recurrence/time-zone semantics for travel, DST gaps/overlaps and device time-zone changes.
- Exact effective-date and correction behaviour for editing due dates, recurrence anchors and activation dates during an open period.
- How an unfinished monthly-account amendment is recovered if the app is deleted/reinstalled or the archive is restored.
- Currency provider, supported currency metadata, rate base/quote semantics, cross-rate path selection and provider outage behaviour.
- Per-entity Merge conflict presentation and the user's resolution choices, including commitment-linked historical answers.
- Backup background scheduling guarantees and user-visible recovery/status copy.
- Exact supported-device/OS matrix and verified privacy mechanism for each Apple surface.
- Whether the 15-minute Lock Screen dismissal policy is supported consistently by the ActivityKit API on every selected minimum OS version and real-device configuration. The product choice is settled by Decision 100; implementation feasibility and timing remain validation items.
- Widget action set, confirmation UX, item overflow/order, stale-data behaviour and action conflict handling.
- Watch cache freshness policy and conflict resolution when iPhone data changes while disconnected.
- Final interaction, accessibility and visual design specifications.

**Approval state:** Draft only. Owner review of this matrix, technical feasibility evidence, implementation test mapping and formal Phase 1 sign-off are still required.
