# Phase 1 — PRD consistency review register

**Repository:** `melusi-k/account`
**Branch:** `product/phase-1-once-off-partial-decision`
**Related PR:** [#3](https://github.com/melusi-k/account/pull/3)
**Review date:** 2026-11-30
**Review status:** CR-01–CR-12 resolution directions and Decision 100 have been accepted and incorporated into PRD-001. Cross-reference consistency, documentation cleanup and the separate acceptance, interaction/accessibility and platform-feasibility gates remain open.
**Formal Phase 1 sign-off:** **Not granted.** The owner’s acceptance in this review approves the proposed direction, not the unfinished PRD or implementation.

## 1. Owner alignment recorded

The owner accepted the review recommendations and the proposed sequence for closing Phase 1. In particular, the owner accepted redesigning Live Activities so they represent an active monthly accounting session rather than attempting to persist across the entire accounting period.

The owner also accepted CR-08's immutable-version approach for completed monthly accounts: reopening creates a separate working version; completed versions remain unchanged; amendment timestamps and field-level before/after values are retained; the latest completed version is authoritative; and re-completion creates a new immutable version.

### Accepted Live Activity direction
- On completion, end the Live Activity promptly and use a 15-minute Lock Screen dismissal window. Dynamic Island presentation ends with the activity; the Lock Screen summary remains briefly, then dismisses. Validate ActivityKit behaviour on supported minimum OS versions.
- Keep the Live Activity visible if the user leaves the app while the accounting session remains incomplete, subject to iOS's maximum eight-hour active duration. If iOS ends it at that limit, do not automatically recreate it during the same session; the user can continue accounting in the app.

The current PRD behaviour must be revised as follows:

- Do not automatically start a Live Activity merely because a new accounting period opens.
- Start the single account Live Activity when the user begins the monthly accounting session, subject to iOS permission and platform availability.
- Show the accounting period, status and factual progress count only.
- Update it as the user records accounting answers.
- End it when the accounting session is completed, or when the system's maximum active duration is reached.
- Do not automatically recreate it during the same session or period after a system duration expiry.
- Retain the in-app on/off preference and manual dismissal concept, but reconcile their detailed rules with this session-based lifecycle.
- If the user explicitly re-enables Live Activities during an active accounting session, the revised restart behaviour must be bounded by the same platform constraints and must not imply an unlimited-duration activity.
- Keep monthly accounting fully usable without a Live Activity.

**Platform evidence:** Apple's ActivityKit documentation states that a Live Activity can be active for up to eight hours. After that it is automatically ended and removed from the Dynamic Island; it may remain on the Lock Screen for up to four additional hours. Apple's HIG recommends Live Activities for tasks/events with a defined beginning and end and durations that do not exceed eight hours. Apple also documents that scheduled starts require an alert configuration, and that starting normally requires the app to be in the foreground unless an App Intent is used.
References:
- https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
- https://developer.apple.com/design/human-interface-guidelines/live-activities
- https://developer.apple.com/documentation/ActivityKit/activity

## 2. Blocking consistency findings

These findings must be resolved in PRD-001 before Phase 1 can be signed off.

| ID | Area | Finding | Required resolution |
|---|---|---|---|
| CR-01 | Live Activity lifecycle | The original period-long lifecycle exceeded ActivityKit's eight-hour active limit and conflicted with Apple's guidance for short/medium duration tasks. | **PRD correction applied:** session-based start, completion, dismissal, re-enable and leave-app/eight-hour expiry rules now replace the period-long lifecycle. The owner selected A: keep the activity visible while the session is incomplete, subject to the eight-hour limit; do not recreate it after system expiry in the same session. **Cross-reference updates:** primary PRD requirement, Decisions 65–77 and 95, AC-040/AC-054, interaction specification and platform assessment reconciled. **Still to verify:** ActivityKit dismissal API behaviour on minimum OS versions and real-device acceptance. |
| CR-02 | Platform minimum | Section 10 said minimum iOS 18 while decision 96 sets a latest-plus-previous-major-release policy for iOS and watchOS. | **PRD correction applied:** Section 10 now follows decision 96, with iOS and watchOS release policies applied independently. Concrete deployment targets are to be selected and recorded at implementation kickoff; feature compatibility must be validated against both supported releases before implementation. **Still to verify:** platform feasibility for each planned capability and concrete targets before implementation. |
| CR-03 | Amount semantics | Amounts are optional, but recurring amount meaning (per occurrence vs period total) was not defined. | **Owner decision: A — per occurrence. PRD correction applied:** each recurring amount is the amount for one scheduled occurrence; a period amount sums eligible occurrences falling in the accounting period while active and not paused. Existing recurrence calendar rules apply; no proration and no inclusion of paused/skipped occurrences. Once-off amount represents the single commitment. Weekly/fortnightly commitments still receive one overall period answer. **Still to verify:** totals, currency conversion, period-boundary and partial-period examples are consistent across all surfaces and acceptance criteria. |
| CR-04 | Accounting boundaries | The configurable accounting day lacked a fully explicit period-boundary, period-label and inclusive/exclusive date rule. | **Owner accepted:** use the last valid day of a month when the selected accounting day does not exist; the next period begins on that adjusted date, and the preceding period ends the day before. **PRD correction applied:** periods are continuous, non-overlapping half-open date ranges [start, next start); start is inclusive and next start exclusive. Day 29–31 short-month adjustments and an illustrative day-31 sequence are specified. Accounting-day changes still take effect from the next period. **Owner decision: A — explicit date-range label. PRD correction applied:** label each period by its inclusive date range using abbreviated month names (for example, “31 Jan – 27 Feb”), not only its starting or ending calendar month. **Still to verify:** boundary examples across recurrence eligibility, reminders and historical navigation. |
| CR-05 | Reminder permission | The default-on preference did not define the affirmative action that authorises the iOS permission prompt. | **Owner accepted:** explain the reminder during onboarding and require a clear affirmative in-app confirmation before requesting iOS permission; the confirmation triggers the system prompt immediately. The default-on preference alone never triggers it. If the user does not confirm, defer the request until they explicitly enable reminders in Settings. If iOS permission is denied or unavailable, retain the in-app preference but mark reminders unavailable, explain the iOS Settings path, and do not schedule notifications until permission is granted. **PRD correction applied** to the behaviour section and Decision 90. **Still to verify:** onboarding/settings interaction, permission-denied and restricted states, and rescheduling behaviour in acceptance criteria. |
| CR-06 | Empty periods | The empty-period rule did not explicitly govern reminders and Live Activities, or explain what happens if a commitment becomes eligible later in the period. | **Owner accepted:** if a period has no eligible commitments, do not create an account or accounting session, start a Live Activity, or send the monthly accounting reminder; show a clear empty-period message. If a commitment becomes eligible later in the same period, make accounting available then and allow the user to begin a session under the normal Live Activity rules. **PRD correction applied** to the primary behavior, reminder rule and Decisions 65, 88 and 89. **Still to verify:** eligibility changes during an open period, reminder scheduling/cancellation and empty-state acceptance criteria. |
| CR-07 | Pause/resume data | Pause/resume behaviour was decided, but stored pause intervals, effective-date semantics and interaction with ending were not sufficiently specified. | **Owner accepted:** keep dated pause history for each recurring commitment; pause start is inclusive and resume date is the exclusive end of the paused interval (active again on the resume date); open pauses remain in effect until resumed or ended; overlapping intervals are consolidated; recurrence cadence is preserved; historical account snapshots remain unchanged. **Owner accepted:** if a commitment is ended while paused, close the open pause interval on the commitment's effective end date; the commitment remains ended and no later occurrences are eligible. **PRD correction applied.** **Still to verify:** boundary examples and acceptance criteria. **PRD correction applied** to the recurring-commitment behaviour. **Still to verify:** examples across accounting-period boundaries, end/pause interactions and acceptance criteria. |
| CR-08 | Historical immutability | Completed accounts are described as immutable, but may be reopened and edited. | **Owner accepted:** completed accounts remain immutable versions; reopening requires explicit confirmation and creates a separate working version; each completed version is preserved; amendments record timestamps and field-level before/after values; the latest completed version is authoritative and prior versions/history remain inspectable; re-completion creates another immutable version. **PRD correction applied** to the primary behaviour and Decision 27. **Still to verify:** unfinished-amendment recovery, version ordering/display, snapshot completeness and acceptance criteria. |
| CR-09 | Backup lifecycle | Changed-data backups, a daily limit, seven daily and four weekly versions lack precise cadence and retention promotion rules. | **Owner accepted:** opt-in changed-data backups; coalesce pending changes; maximum one successful automatic backup per rolling 24 hours; failed attempts do not consume the limit; retry at a suitable background opportunity without tight loops; atomic temporary snapshot plus integrity/format validation before promotion; retain seven most recent successful daily snapshots and latest successful snapshot from each of four most recent completed ISO weeks; one physical copy can satisfy both retention roles; no snapshot without changes; never replace last known-good with incomplete data. **PRD correction applied** to Decisions 35 and 93. **Still to verify:** backup scheduling/background execution feasibility, retention edge cases, interruption/corruption recovery, user-visible backup status and acceptance criteria. |
| CR-10 | Archive Merge | Duplicate handling is defined for commitments but not fully for monthly accounts, settings, currency preferences, snapshots and other archive records. | **Owner accepted:** distinct Replace and non-destructive Merge operations; pre-restore validation and preview; Replace creates a recoverable safety snapshot and applies atomically with rollback; Merge starts from local data, matches stable IDs first, imports non-conflicting records, and sends conflicting IDs to user review rather than silently overwriting or auto-merging. Similar names with different IDs are possible duplicates: user may import as a separate record or skip; name-only matching must never replace the local record. Preserve completed monthly accounts and immutable versions from both sources, historical answers/notes/pause history/exchange-rate snapshots and referential integrity; local settings/currency remain by default with imported preferences reviewed separately; preserve category identity/history; preview additions/conflicts/skips; all-or-nothing application and restore provenance. **PRD correction applied** in Decisions 28, 30 and 97 and Settings summary. **Still to verify:** detailed per-entity conflict UX, archive schema compatibility, rollback/recovery implementation feasibility and acceptance criteria. |
| CR-11 | Exchange-rate completion | Fresh retrieval, 24-hour cache age and snapshots were described, but failure-at-completion, partial totals, rounding and snapshot detail were incomplete. | **Owner accepted:** fresh retrieval at completion; cached rates only when provider effective timestamp is no more than 24 hours old; no stale-rate fallback; direct or cross-currency conversion with every rate leg retained; completion proceeds when rates are unavailable but converted totals are explicitly partial or unavailable with included/excluded counts and original-currency exclusions; decimal arithmetic and currency minor-unit precision; round each converted line before summing; snapshot source and converted amounts, currencies, all rate legs, provider, effective/retrieval timestamps, fresh/cached status and exclusion reasons; completed conversions remain immutable after display-currency changes. **PRD correction applied** in Decision 98. **Still to verify:** provider feasibility/reliability, currency metadata and minor-unit rules, cross-rate handling, rounding examples, partial/unavailable presentation and acceptance criteria. |
| CR-12 | Privacy guarantees | Locked-device placeholders were promised across widgets, complications and Live Activities without separating app-enforced protections from OS/user-controlled settings. | **Owner accepted:** home-screen widgets use WidgetKit Data Protection and an appropriate entitlement for a locked-device placeholder, subject to supported-OS validation and fail-closed behaviour; Apple Watch app uses only validated watchOS lock-state protections and does not overpromise; complications and Smart Stack use privacy-sensitive system redaction governed by Always-On/Hide Sensitive Complications settings; Live Activities expose only period label, status and progress and do not promise app-forced locked-state placeholders; app-switcher privacy screen remains app-enforced on backgrounding. Test locked/unlocked, reboot-before-first-unlock, Always-On and redaction configurations, and label each guarantee as app-enforced or OS/user-controlled. **PRD correction applied** in Decision 99 and surface-specific requirements. **Still to verify:** exact API/entitlement feasibility for minimum OS targets, device test coverage and acceptance criteria. |

## 3. Further specification gaps to close

These items should be resolved in the PRD or its linked acceptance criteria before implementation. Where a product trade-off is required, bring it to the owner rather than silently choosing.

### Commitments and recurrence
- Define handling of once-off commitments created after their due date or after their due period is complete.
- Define edits to due dates, recurrence rules and first due dates during an open accounting period, including eligibility consequences.
- Validate pause-history examples across accounting-period boundaries, including an open pause, overlapping pauses and ending while paused.
- Define behaviour when the first due date precedes the activation date.
- Define effective-date semantics when ending a recurring commitment.
- Define what happens to answers in an unfinished account when a commitment is deleted.
- Define visibility rules for active, ended and archived commitments and the meaning of the status filter.

### Monthly accounting
- Define exact pending, in-progress, completed and no-eligible-commitments states.
- Define period naming when the accounting day is not the first of the month.
- Define adding an eligible commitment after an unfinished account has started.
- Define progress-count calculation when eligibility changes.
- Define navigation and completion order for multiple unanswered historical periods.
- Define reopening, editing and re-completing a historical account, including the authoritative version.

### Currency
- Define converted-amount rounding and currency precision.
- Define how incomplete totals are labelled when some amounts cannot be converted.
- Define the effect of changing primary display currency on completed accounts.
- Define whether snapshots are stored by currency pair and how provider base currency is handled.

### Backup and export
- Define interrupted/partial backup handling and atomicity.
- Define archive integrity/version compatibility validation and corrupted-archive handling.
- Define wrong-password and wrong-recovery-key behaviour.
- Define rollback if restore fails partway through.
- Validate per-entity Merge conflict handling, including same-ID divergent records, commitment duplicates and imported settings preferences.
- Validate preservation and inspection of both local and imported immutable monthly-account histories when the same period exists in both archives.
- Define acceptance criteria for Replace safety snapshots, atomic restore and rollback after interrupted or failed application.

### Widgets and Apple Watch
- Define item overflow and ordering for every supported widget size.
- Define how a pause quick action obtains a pause duration; it must not silently invent one.
- Define authentication/confirmation behaviour for widget actions.
- Define initial Watch cache population, staleness indication and conflict resolution.
- Define commitment status presentation on Watch before the current-period answer is recorded.

## 4. Documentation corrections

- Correct decision numbering and remove the duplicate no-eligible-commitments decision; retain one canonical decision for that behaviour.
- Remove or replace the unfinished `[measure]`, `[owner]` and `[date]` placeholders in capability targets.
- Update repository context that is stale (including the statement that the repository contains only a README).
- Make Feed Good references optional historical rationale, not prerequisites for understanding account requirements.
- Replace non-testable navigation wording with concrete navigation expectations.
- Reconcile repeated requirements across sections 4, 6 and 11 so there is one authoritative statement and summaries remain consistent.

## 5. Completion gates and status

| Gate | Status | Evidence required to close |
|---|---|---|
| PRD consistency review | In progress | Validate the incorporated CR-01–CR-12 corrections across the full PRD, complete documentation cleanup and re-review for consistency. |
| Acceptance criteria and edge-case matrices | Approved baseline — owner-delegated review completed 2026-11-30 | 62 scenarios across onboarding, commitments, recurrence, periods, accounting history, currency, backup/restore, Apple surfaces, privacy, accessibility and resilience; reconcile full PRD coverage, resolve open questions and map scenarios to implementation tests. |
| Interaction and accessibility specification | Initial specification — owner review pending | Screen inventory, navigation, interaction patterns, global states, VoiceOver, Dynamic Type, contrast, 44 × 44 pt targets, safe areas, privacy-state and Apple-surface constraints; final design choices and device validation remain open. |
| Platform feasibility | Initial Apple evidence assessment created — implementation/device validation pending | [PHASE-1-PLATFORM-FEASIBILITY.md](./PHASE-1-PLATFORM-FEASIBILITY.md) records documented capabilities and constraints; verify exact entitlements, locked-state behaviour, background scheduling and feature availability on the selected minimum OS/device matrix. Validate the 15-minute Live Activity dismissal API on supported OS/device combinations and resolve the Watch locked-state question. |
| Owner review and formal Phase 1 sign-off | Not reached | Present corrected PRD and closed gates; obtain explicit owner sign-off. |

## 6. Sign-off control

- The owner has accepted the recommended resolution approach recorded in this register.
- This does **not** constitute formal Phase 1 sign-off.
- The 62-scenario acceptance baseline is approved under owner-delegated authority; this does not close the separate consistency, design, platform, implementation-evidence or release gates.
- The initial iOS foundation was separately authorised and is in progress. Broader feature implementation and release approval remain subject to their own gates and explicit owner authorisation.
- This register is the review findings record. PRD-001 remains the product requirements source of truth; accepted changes must be incorporated into PRD-001 and the checklist before final sign-off.


## CR-01 follow-up — post-completion dismissal (Decision 100)

**Owner decision accepted:** 15-minute Lock Screen dismissal window after completion. This gives the user a brief opportunity to see the completed account without leaving financial context visible on the Lock Screen for hours. The activity ends promptly; Dynamic Island presentation is removed on ending, while the Lock Screen summary is scheduled to dismiss after 15 minutes.

**Documentation:** PRD-001 Decision 100, primary Live Activity requirement and Decision 66 updated; AC-054 updated; interaction/accessibility and platform-feasibility specifications updated. **Still to verify:** supported ActivityKit dismissal API behaviour on the selected minimum OS versions and real-device acceptance. This decision does not close CR-01 platform validation or grant Phase 1 sign-off.


## Cross-document traceability pass — 2026-11-30

- **Decision numbering:** corrected the missing Decision 100 entry in PRD-001 section 11. The PRD now contains 100 sequential, unique numbered decisions; the header and checklist count agree.
- **Live Activity lifecycle:** aligned the 15-minute post-completion policy across the PRD primary requirement, Decision 66, Decision 100, AC-040, AC-054, interaction specification and platform assessment. AC-040 and AC-054 now test independent lifecycle paths rather than impossible sequential combinations. The acceptance open-question list now treats the product choice as settled and leaves API/device feasibility as validation.
- **Acceptance traceability:** a scan of the 60 original scenarios found seven owner decisions without an explicit acceptance-criteria reference (Decisions 5, 24–26, 33, 39–40). Added coverage for the four starter categories, reminder-time selection and permission states, backup/deletion guidance, and the single-profile/no-sharing MVP boundary. The matrix now has 62 scenarios (AC-001–AC-062), with AC-021 split into AC-021a and AC-021b.
- **Still open:** implementation test mapping and evidence for all 62 approved scenarios; technical feasibility, exact OS/device targets and real-device tests; final interaction/accessibility review; and formal Phase 1 sign-off. This pass improves traceability but does not certify every requirement as fully tested.
