# Phase 1 — Product decision checklist

**Status:** Owner decision groups resolved — 104 recorded, 0 open; separate design, implementation-evidence, platform and release gates remain open  
**Source of truth:** PRD-001 — Commitments and Monthly Account  
**Decision register:** PRD-001 section 11  
**Last reviewed:** 2026-12-01

## Purpose

This checklist creates a finite finish line for Phase 1 product definition. It separates owner decisions that still need an answer from implementation, design and acceptance work that can be specified after the product scope is agreed.

- **Recorded:** 104 owner decisions are captured in PRD-001 section 11.
- **Remaining:** 0 owner decisions are listed below.
- **Implementation authority:** The initial iOS foundation and BL-01 V1 work were separately authorised. Implementation code for BL-02–BL-05 is present in the repository and its delivery state is recorded in the build backlog; this checklist does not establish blanket or retrospective authorisation for that work. Verify scope-specific authorisation before expanding implementation. No PR merge, release or Phase 1 sign-off is authorised by this checklist.

All 18 finite owner-decision groups are answered. Do not reopen them unless the owner asks or validation reveals a genuine contradiction. Work through the separate completion gates below; add a new owner decision only when a genuine product choice cannot be resolved through requirements, design or technical validation.

## Remaining owner decisions

### Commitments and list

- [x] **D01 — Required fields and validation:** Require name, category and commitment type for every commitment; once-off requires a due date; recurring requires activation start date and separate first due date. Amount and note are optional. Validate required values and dates without losing entered values.
- [x] **D02 — Duplicate commitments:** Warn when a new commitment has the same or a very similar name as an existing one, but let the user continue or cancel. Do not block creation or automatically merge records.
- [x] **D03 — Once-off dates and eligibility:** Require a due date; include the once-off commitment in the accounting period containing that due date, regardless of its creation date.
- [x] **D04 — Amount entry rules:** Amounts are optional; an explicitly entered zero is valid and distinct from blank. Apply decimal precision and input limits appropriate to the selected currency.
- [x] **D05 — Category maintenance:** Allow custom categories to be renamed and deleted. Before deletion, require active commitments to be reassigned to another category. Preserve historical category names in completed accounts.
- [x] **D06 — List organisation:** Group active commitments by category by default. Let users turn grouping off and sort alphabetically, by due date or by recently added.
- [x] **D07 — Findability:** Provide search by commitment name and filters by category, commitment type and status.

### Recurrence and monthly accounting

- [x] **D08 — Calendar edge cases:** When a scheduled day does not exist, use the last valid day of that month. A yearly 29 February commitment occurs on 28 February in non-leap years. Preserve the original recurrence anchor so adjusted dates do not shift the ongoing schedule.
- [x] **D09 — Account walkthrough order:** Present eligible commitments using the same grouping and sorting preferences selected for the commitments list.
- [x] **D10 — In-progress account recovery:** Save each answer immediately, resume an unfinished account where the user left off, and allow answers to be changed until completion. Completed accounts retain the existing explicit-reopening and edit-history safeguards.
- [x] **D11 — Period with no eligible commitments:** Show that there is nothing to account for; do not create an empty monthly account or require the user to complete or confirm an empty period. Do not create an accounting session or Live Activity, or send the monthly accounting reminder, while the period remains empty. If a commitment becomes eligible later in the period, make accounting available then and allow the user to begin a session normally.

### Onboarding, reminders and currency

- [x] **D12 — Reminder defaults and changes:** Default the in-app monthly reminder preference to on, but require a clear affirmative in-app confirmation after explaining the reminder before requesting iOS notification permission. The confirmation triggers the system prompt; the default alone does not. If the user does not confirm during onboarding, defer the request until explicit enablement in Settings. If permission is denied or unavailable, retain the preference but mark reminders unavailable until permission is granted.
- [x] **D13 — Onboarding requirements:** Keep onboarding minimal. Require only essential setup, including accounting day, primary currency and reminder time, before commitment recording. Make optional features such as iCloud backup, app lock and Live Activities skippable and configurable later.
- [x] **D14 — Exchange-rate source and transparency:** Use a reputable financial data provider. Make the exchange-rate source and rate date available when users inspect converted totals. Selection of a specific provider remains subject to feasibility validation.

### Backup and companion surfaces

- [x] **D15 — iCloud backup lifecycle:** When opted in, back up changed data subject to a maximum of one successful automatic backup per rolling 24 hours; coalesce pending changes, do not create unchanged snapshots, and retry failed/unavailable backups at a suitable background opportunity. Promote only complete, integrity-validated snapshots; never replace the last known-good backup with an incomplete one. Retain the seven most recent successful daily snapshots and the latest successful snapshot from each of the four most recent completed ISO weeks, without duplicating a snapshot that qualifies for both. Restore remains an explicit user action.
- [x] **D16 — Home-screen widget scope:** Show only commitments eligible for the current accounting period. Keep quick actions to the selected actions already agreed, such as pausing/resuming recurring commitments; full creation and editing remain in the app.
- [x] **D17 — Live Activity re-enablement:** Turning Live Activities back on during an active monthly-accounting session restarts that session's single activity with the latest status and progress, where iOS permits. Explicit re-enablement overrides a prior manual dismissal for that session.

### Release boundary

- [x] **D18 — Minimum platform scope:** Support the latest and immediately preceding major iOS and watchOS releases. The watch companion requires a paired iPhone on a supported iOS version. Validate feature-specific availability against those minimum versions before implementation.

## Already decided — do not reopen unless the owner asks

PRD-001 section 11 already records decisions covering:

- Core product principle, categories, optional amounts, primary currency default and multi-currency conversion.
- Accounting day, monthly review cadence, kept/not kept/partly kept answers, missed periods and historical-account integrity.
- Once-off partly-kept carry-forward; recurring frequencies, activation/due dates, eligibility, dated pause/resume history (inclusive pause start, exclusive resume boundary, consolidated overlapping intervals, end-while-paused handling) and period-boundary behaviour.
- Commitment editing/deletion; completed monthly accounts as immutable versions; explicit-confirmation reopening into a separate working version; timestamped field-level before/after amendment history; latest-completed-version authority; inspectable prior versions; and a new immutable version on re-completion.
- Exchange-rate refresh and age limits; completion-time fresh/cached rate selection, partial/unavailable total handling, currency-specific rounding, full conversion snapshots and immutability after display-currency changes.
- Reminder-time selection, notification-permission timing and denied-permission guidance.
- Full encrypted/unencrypted archive export and recovery key option; explicit Replace/Merge restore with pre-restore validation/preview, recoverable safety snapshot and atomic rollback for Replace, non-destructive local-first Merge, stable-ID-first matching, user-reviewed conflicts/possible duplicates, preservation of immutable history and referential integrity, and separate review of imported settings.
- Opt-in private iCloud backup; changed-data coalescing; rolling 24-hour successful-backup limit; failed-attempt retry; atomic integrity-validated snapshots; seven daily plus four weekly ISO-week retention; no duplicate physical snapshot for overlapping retention roles; explicit restore; and clear backup failure/deletion guidance.
- Optional app lock, device-passcode fallback and app-switcher privacy; distinct app-enforced versus OS/user-controlled privacy guarantees for widgets, Watch surfaces, complications, Smart Stack and Live Activities.
- Single-user/single-profile MVP and no sharing.
- Interactive home-screen widgets, selected quick actions, displayed information, lock privacy and multiple widget instances.
- Apple Watch companion scope, view-only behaviour, current-period progress, cache/refresh, complication and Smart Stack behaviour and privacy.
- iPhone Live Activity content, privacy, refresh, lifecycle, dismissal, automatic start, in-app control, immediate shutdown, saved preference, availability explanation, preview and iOS Settings guidance.

## Separate completion gates — not additional owner decisions

These are delivery/acceptance tasks, not questions to keep extending the decision count:

- Complete the PRD consistency review and resolve contradictions or duplicated wording.
- **Initial draft created:** [PHASE-1-ACCEPTANCE-CRITERIA.md](./PHASE-1-ACCEPTANCE-CRITERIA.md) — 62 scenarios reviewed under owner-delegated authority on 2026-11-30; product/platform dependencies and implementation-test mapping remain open.
- **Initial draft created:** [PHASE-1-INTERACTION-ACCESSIBILITY.md](./PHASE-1-INTERACTION-ACCESSIBILITY.md) — owner review, final design choices and device validation remain open. Cover VoiceOver, Dynamic Type, colour contrast, 44 × 44 pt targets, safe areas, light/dark appearance and privacy states.
- **Initial assessment created:** [PHASE-1-PLATFORM-FEASIBILITY.md](./PHASE-1-PLATFORM-FEASIBILITY.md) — verify exact entitlements, locked-state behaviour, background scheduling and feature availability on supported OS/device combinations; resolve open product/platform questions before implementation.
- Review the complete PRD with the owner and obtain explicit Phase 1 sign-off.

## Consistency review register

- **Register:** [PHASE-1-REVIEW-REGISTER.md](./PHASE-1-REVIEW-REGISTER.md)
- **Review findings:** Recorded on 2026-11-30. The owner accepted the recommended resolution approach, including the session-based Live Activity direction.
- **Consistency review:** In progress; CR-01's primary lifecycle correction, CR-02's stale minimum-iOS correction, CR-03's recurring amount semantics and CR-04's deterministic accounting-period boundary rule have been applied to PRD-001. CR-01 cross-reference alignment has been updated in the primary requirement, Decisions 65–77 and 95, AC-040/AC-054 and the linked specifications; ActivityKit dismissal API and real-device validation remain open; CR-02 capability-level platform feasibility and concrete deployment targets remain open; CR-03 cross-surface totals, currency conversion and acceptance criteria remain open; CR-04's date-range period label has been decided and added to PRD-001; cross-surface boundary validation remains open. CR-05's reminder-consent correction has been applied to PRD-001 and Decision 90; onboarding/settings interaction, denied/restricted states and rescheduling acceptance criteria remain open. CR-06's empty-period correction has been applied to PRD-001's primary behavior, reminder rule and Decisions 65, 88 and 89; eligibility changes during an open period, reminder scheduling/cancellation and empty-state acceptance criteria remain open. CR-07's pause-history correction, including ending a commitment while paused, has been applied to PRD-001; boundary examples and acceptance criteria remain open. CR-08's immutable-version correction has been applied to the primary historical-account behaviour and Decision 27; unfinished-amendment recovery, version ordering/display, snapshot completeness and acceptance criteria remain open. CR-09's backup lifecycle correction has been applied to PRD-001 Decisions 35 and 93; background scheduling feasibility, retention edge cases, interruption/corruption recovery, backup-status presentation and acceptance criteria remain open. CR-10's Replace/Merge resolution has been applied to PRD-001 Decisions 28, 30 and 97 and the Settings summary; similar-name/different-ID records can be imported separately or skipped, never substituted for local records based on name alone; per-entity conflict UX, archive compatibility, rollback feasibility and acceptance criteria remain open. CR-11's exchange-rate completion correction has been applied to PRD-001 Decision 98; provider feasibility, currency metadata, cross-rate handling, rounding examples, partial/unavailable presentation and acceptance criteria remain open. CR-12's privacy correction has been applied to PRD-001 Decision 99 and the surface-specific requirements; exact API/entitlement feasibility, device test coverage and acceptance criteria remain open. Documentation cleanup and full cross-reference validation remain open.
- **Acceptance criteria and edge-case matrices:** Approved baseline — [PHASE-1-ACCEPTANCE-CRITERIA.md](./PHASE-1-ACCEPTANCE-CRITERIA.md), 62 scenarios approved as the Phase 1 baseline on 2026-11-30; product/platform dependencies and implementation-test mapping remain open.
- **Interaction and accessibility specification:** Initial specification — [PHASE-1-INTERACTION-ACCESSIBILITY.md](./PHASE-1-INTERACTION-ACCESSIBILITY.md); owner review, final design choices and device validation remain open.
- **Platform feasibility:** Initial Apple evidence assessment created — [PHASE-1-PLATFORM-FEASIBILITY.md](./PHASE-1-PLATFORM-FEASIBILITY.md). Implementation/device validation and open questions remain; not closed.
- **Formal Phase 1 sign-off:** Not granted. Owner acceptance of the review recommendations is not approval of the unfinished PRD.
- **Implementation:** Not authorised.

The review register records findings and accepted resolution direction. PRD-001 remains the requirements source of truth and must be updated consistently before final sign-off.

## Completion rule

Phase 1 is complete only when D01–D18 are resolved, the separate completion gates are addressed to the owner's satisfaction, PRD-001 is internally consistent, and the owner explicitly signs off. Feature implementation and release approval remain subject to their own gates. The initial iOS foundation was separately authorised; this checklist does not grant blanket feature implementation or release approval.


### Newly recorded owner decision
- [x] **Decision 100 — Live Activity post-completion dismissal:** End the activity promptly and dismiss its Lock Screen presentation after 15 minutes; Dynamic Island presentation is removed when the activity ends. Platform/API and real-device validation remain open.
- [x] **Decision 101 — Three-tab primary navigation:** The iPhone app's root navigation is a tab bar with three tabs: Commitments, Account and Settings. Recorded 2026-12-01; covers tab navigation only, not the proposed three-step onboarding.
- [x] **Decision 102 — Daylight saving has no effect on dates:** Due dates, recurrence occurrences and accounting-period boundaries are civil calendar dates with no time of day, so a clock change never moves them. No separate daylight-saving rule is needed; deterministic tests stay as a regression check. Recorded 2026-12-01.
- [x] **Decision 103 — Same calendar date across time zones:** A due date or accounting period keeps its calendar date when the device time zone changes. Only "today" (which period is current) follows the device's time zone. Recorded 2026-12-01.
- [x] **Decision 104 — Tie-break for sorted lists:** Items with equal values for the selected sort key are ordered by name A to Z ignoring case, then oldest-added first, in the Commitments list and the monthly walkthrough. Recorded 2026-12-01.
