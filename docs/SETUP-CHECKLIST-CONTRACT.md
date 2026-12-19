# First-week setup checklist — product and technical contract

**Issue:** [#284](https://github.com/melusi-k/account/issues/284)  
**Parent:** [#283 Commitment clarity](https://github.com/melusi-k/account/issues/283)  
**Stage:** 0 — product and technical contract  
**Status:** Complete; implementation is not authorised by this document  
**Decision baseline:** 19 December 2026

## 1. Product intent

Help a new person establish a useful commitment register during their first week without repeating the mandatory first-launch configuration or being forced through another wizard.

The checklist appears at the top of **Commitments** and contains four plain-language steps:

1. Add the bills and other commitments you hold.
2. Set the due day for each commitment that has a due schedule.
3. Turn on the reminder for the morning a commitment is due.
4. Add your household.

It is a short-lived, contextual guide. It is not a dashboard, financial score, streak, progress ring or gate to using the app.

## 2. Decisions

| ID | Decision | Contract |
|---|---|---|
| SETUP-01 | Start event | The first successful app launch, recorded by the root app shell. It is not delayed until the person first visits Commitments or finishes the existing first-launch sheet. |
| SETUP-02 | First-week window | Seven local calendar dates, inclusive of the launch date. The checklist expires at the start of the eighth date. Use calendar-day arithmetic, not a fixed 168-hour duration. |
| SETUP-03 | Time-zone stability | Capture the time-zone identifier with the first-use date. Evaluate the seven-day window in that captured time zone so travel or a device time-zone change does not restart or extend it. Use Gregorian civil-date arithmetic consistent with the app's ISO civil dates. |
| SETUP-04 | Clock changes | Keep the original first-use timestamp immutable. Persist the greatest observed wall-clock instant and never move effective time backwards; a clock rollback therefore cannot extend the window. An offline app cannot reliably distinguish a deliberate forward clock jump from real elapsed time; document this platform limitation and do not add a network time dependency. |
| SETUP-05 | Existing installs | At rollout, an install with completed first-launch setup and no checklist lifecycle marker is classified as an existing user and is not enrolled. A genuinely new install (setup not completed and no existing commitment data) is enrolled on its first successful launch. If lifecycle metadata is missing but existing commitments or completed setup are present (e.g. restored data), classify as existing rather than restarting onboarding. |
| SETUP-06 | Surface | Show inline at the top of Commitments, above the list and overview. It must not replace the empty state, block navigation, or require a linear sequence. |
| SETUP-07 | Completion source | Derive each task's state from persisted commitment/settings/household records. Never store per-task booleans or let the user tick a task manually. Persist only checklist lifecycle metadata (cohort/start, captured time zone, last observed time, dismissal/closure state). |
| SETUP-08 | Add commitments | Complete when at least one saved commitment is not ended. A paused commitment still counts as a commitment the person holds. An unsaved draft does not count. While the checklist remains open, ending/deleting all commitments makes this task incomplete again. Once the checklist has auto-closed, later edits do not reopen it automatically. |
| SETUP-09 | Due-day completeness | Inspect every saved, non-ended commitment. A once-off commitment is configured when its due date parses as a valid CivilDate. A recurring commitment is configured when its supported frequency/interval and first-due anchor are valid; activation date, when present, must also parse. The first-due anchor is the source of weekday/day/month cadence for weekly, fortnightly, monthly and yearly schedules. Month-end clamping remains the existing recurrence engine's responsibility. Paused commitments remain in scope because their schedule still exists. A commitment type with no due-date concept is excluded, not treated as missing. No new schedule semantics are introduced. |
| SETUP-10 | Due-morning reminder | Complete only when the due-morning preference is enabled, its own time-of-day value is valid, and iOS notification permission is granted. The task links to the existing Settings reminder control; it does not create a second reminder preference or reuse the month-end reminder. |
| SETUP-11 | Permission flow | Enabling the due-morning reminder is an explicit user action and must be the only trigger for requesting iOS notification permission. If permission is not determined, show the existing explanation and request permission after the explicit enable action. If denied, preserve the in-app preference, show that delivery is unavailable and provide the iOS Settings route; do not mark the task complete until permission is granted. Denial never blocks core app use and never silently changes the preference. Align implementation with #158 and existing BL-06 permission rules. |
| SETUP-12 | Household definition | A household is set up when a real household record exists in the approved FIN-15 model and the current user has an authorised owner/admin membership. Inviting or receiving acceptance from another member is not required to complete setup; a single-person household is valid. Member invitations are a later optional action. |
| SETUP-13 | Household availability | There is no household persistence model in the current app. Do not create a temporary local-only household or infer one from a name. Until #90/#288 has delivered the approved household model and security/sync contract, show the household row as unavailable/“Coming soon”; it is not an applicable task and does not block automatic checklist closure. Once household capability ships, it becomes actionable for currently enrolled users whose first-week window is still open and remains available through the setup guide for everyone else. A previously auto-closed checklist is not silently reopened. |
| SETUP-14 | Automatic closure | When all currently applicable tasks are complete, record an auto-closed lifecycle state and hide the checklist. Closure is monotonic: later edits do not cause it to reappear automatically. The user can explicitly reopen the guide. |
| SETUP-15 | Manual dismissal | Provide “Not now” to hide the checklist without completing any task. Dismissal is not completion and does not reset the first-use date. Provide a stable “Setup checklist” entry in the Commitments list-options menu so it can be reopened during or after the first week. Reopening an expired guide does not restart its timer. |
| SETUP-16 | Expiry | At the start of the eighth local calendar date, hide the automatic checklist and record expiry. Preserve every commitment and setting exactly as saved. The guide remains explicitly reopenable from Commitments; after expiry it is a self-service setup guide, not an automatically resurfacing first-week panel. |
| SETUP-17 | Existing first-launch flow | Do not duplicate accounting day, primary currency, month-end reminder time, backup opt-in or other existing first-launch setup. The checklist is shown after the existing setup sheet is dismissed and the person can reach Commitments. |
| SETUP-18 | No forced permissions | Notification permission is optional. The app remains fully usable if permission is denied, and the checklist can be dismissed or expire while the reminder task remains incomplete. |

## 3. Task presentation contract

| Task | Incomplete state/action | Complete state |
|---|---|---|
| Add commitments | “Add your bills and commitments” → open the existing Add Commitment form | “Commitments added” |
| Set due days | “Set a due day for each commitment” → open the existing commitment list; the person edits individual records using the existing form | “Due days set” |
| Due-morning reminder | “Turn on the due-morning reminder” → open Settings at the existing reminder control and its explanation | “Due-morning reminder on” only when preference, valid time and permission are all ready |
| Household | Before FIN-15 delivery: “Household setup is coming soon” (informational, disabled, not applicable). After delivery: “Add your household” → open the approved household creation flow | “Household created” when the current user has an authorised owner/admin membership |

The checklist must use concise, neutral language. Avoid percentages, celebratory gamification, urgency, shame or claims that a payment/commitment is verified.

## 4. Lifecycle and persistence

### 4.1 Lifecycle states

- **Not enrolled:** existing install or otherwise ineligible.
- **Active:** enrolled and inside the first-week window.
- **Dismissed:** hidden by the person; available through the explicit reopen entry.
- **Auto-closed:** all applicable tasks became complete; remains closed automatically.
- **Expired:** the first-week window elapsed; remains hidden automatically.
- **Reopened:** an explicit presentation state only; it does not change the original start/expiry dates or reverse an auto-closed/expired lifecycle fact.

The UI derives task states every time it appears and after relevant persisted data changes. It does not maintain a second task checklist database.

### 4.2 Metadata

Use a small, namespaced UserDefaults lifecycle record (or an equivalent existing app-preferences store after code inspection) for:

- enrollment disposition/version;
- immutable first-use timestamp;
- captured time-zone identifier;
- last observed wall-clock timestamp;
- dismissed/auto-closed/expired lifecycle timestamps.

Do not add a SwiftData model or schema version solely for this presentation lifecycle. Do not store task-completion booleans. If implementation discovers that the lifecycle must be shared across devices or included in archive restore, stop and return for a separate product/data decision rather than silently expanding scope.

### 4.3 Restore and reinstall

- Existing records plus missing checklist metadata classify as an existing install; do not unexpectedly show first-week onboarding after restore.
- If the app is genuinely empty and first-launch setup is incomplete, enrol on first successful launch.
- Reinstall without recoverable app data is a new local install; no server identity or device fingerprint is introduced to infer prior use.
- Archive export/import does not carry checklist lifecycle state in this first version. Restoring commitment data into a fresh install suppresses automatic first-week enrolment as described above.

## 5. Navigation and interaction

- Each actionable row navigates to the existing source-of-truth feature.
- Adding/editing commitments elsewhere updates the checklist without requiring a return journey through the checklist.
- The due-day row must not open a parallel bulk editor or silently fill dates.
- The reminder row must deep-link to the due-morning control, not the month-end reminder.
- The household row must route only to the approved FIN-15 household feature once it exists.
- The checklist is visible in both empty and populated Commitments states and remains subordinate to the primary Add Commitment action.
- “Not now” and “Setup checklist” are accessible controls with clear VoiceOver labels and at least 44pt hit targets.

## 6. Dependencies and boundaries

- Existing commitment data and validation: #9 and #10.
- Due-morning reminder preference, scheduling and explicit permission behaviour: #158, ReminderPreferences, DueMorningReminder, SettingsView.
- Existing first-launch setup and root lifecycle: FirstLaunchSetup, FirstLaunchSetupView, ContentView.
- Household creation and authorisation: FIN-15 #90 and shared-bill interaction contract #288. Household implementation requires the separate privacy/security/sync approval defined there.
- Accessibility baseline: #18 and the existing accessibility audit.

No changes to accounting eligibility, recurrence anchors, pause history, monthly answers, transaction semantics or completed-account snapshots are permitted as part of this checklist.

## 7. Implementation sequence (Stage 1)

1. Add a pure, testable checklist lifecycle/state resolver with injected clock, calendar and time zone.
2. Add first-launch cohort detection and immutable lifecycle metadata in the root app shell, including legacy-install/restore handling.
3. Add pure completion predicates for active commitment existence, valid due schedules, reminder preference/time/permission and household availability/membership.
4. Add the inline Commitments checklist and stable reopen entry point; route rows to existing features.
5. Complete the due-morning explicit permission UX with #158; ensure denied permission is represented accurately.
6. Add UI refresh wiring so changes from other screens immediately recalculate the checklist.
7. Keep household task unavailable until #90/#288's approved model and security contract ship; do not add a placeholder persistence model.

## 8. Acceptance and verification plan

| ID | Required evidence |
|---|---|
| SETUP-T01 | New install is enrolled on first successful launch; first-launch sheet completion does not restart the clock. |
| SETUP-T02 | Existing install with completed setup is not enrolled when metadata is first introduced. |
| SETUP-T03 | Restored data with missing lifecycle metadata is not treated as a new install. |
| SETUP-T04 | Seven local calendar dates are included; expiry occurs at the start of date eight, including month/year boundaries and DST transitions. |
| SETUP-T05 | Captured time zone keeps the expiry date stable when device time zone changes. |
| SETUP-T06 | Clock rollback cannot move effective time backwards or extend the window; forward clock-jump limitation is documented. |
| SETUP-T07 | Unsaved draft does not complete “Add commitments”; a saved non-ended commitment does. Paused commitments count; ended/deleted commitments do not while checklist remains open. |
| SETUP-T08 | Once-off valid due date and each supported recurring anchor/frequency complete the due-day task; malformed/missing dates do not. |
| SETUP-T09 | A commitment type without a due-date concept does not block due-day completion. |
| SETUP-T10 | Due-morning preference off, invalid/missing time, permission not determined and permission denied each produce the correct incomplete/explanatory state. |
| SETUP-T11 | Explicit enable requests permission; no automatic prompt occurs on launch or checklist display; denial preserves preference and does not block the app. |
| SETUP-T12 | Household row is informational/non-blocking before FIN-15; after FIN-15 it completes only for an authorised household owner/admin membership. |
| SETUP-T13 | All actionable rows navigate to existing feature destinations; no duplicate data-entry path is introduced. |
| SETUP-T14 | Changes made outside the checklist refresh derived task state; no manual tick or task boolean can falsify completion. |
| SETUP-T15 | All applicable tasks complete → automatic closure; later record changes do not auto-reopen. |
| SETUP-T16 | “Not now” hides without completion; explicit reopen works without resetting the start/expiry date. |
| SETUP-T17 | Expiry hides automatic presentation, preserves records, and leaves the guide explicitly reopenable without restarting the first week. |
| SETUP-T18 | VoiceOver, Dynamic Type, light/dark appearance, empty/populated list, permission denied, missing household capability and navigation states are covered. |
| SETUP-T19 | No SwiftData schema change, financial record mutation, analytics/logging of household/commitment details or changes to monthly-account history are introduced by the checklist. |

## 9. Explicit non-goals

- Replacing or repeating first-launch setup.
- Mandatory onboarding wizard or a blocked Commitments screen.
- Automatic creation, inference or editing of commitments, due dates, reminders or household members.
- Requiring another household member to accept an invitation.
- A new household model before FIN-15 approval.
- New reminder types, reminder time defaults or notification behaviour unrelated to #158.
- Scores, rings, streaks, percentages, badges or financial judgement.
- Syncing checklist lifecycle metadata or introducing server identity.

## 10. Stage 0 exit

Stage 0 is complete when this contract is reviewed and linked from #284, the decisions and dependencies are recorded, and implementation acceptance evidence is enumerated. This is a planning/specification completion only. Stage 1 implementation requires its own explicit authorisation and must not be inferred from Stage 0 completion.
