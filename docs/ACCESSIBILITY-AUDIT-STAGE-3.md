# Stage 3 accessibility audit (BL-07)

Date: 2026-12-03. Audited state: `main` at the Stage 3 Batch B merge
(`4463221`, Batch A `913a63f` + Batch B `28c98ec`).
Scope: every view in `Sources/Account` (20 files), the reminder scheduling and
settings work from BL-06, and the UI journey test suite in `Tests/AccountUITests`.

Evidence standard: an automated assertion that runs green in CI counts as scenario
evidence and is labelled owner-accepted (owner rule, 3 December). Anything that
needs a physical device or manual assistive-technology pass is listed as deferred,
never claimed. Device pass is not a blocker (owner, 3 December).

## What was checked, and how

| Area (BL-07) | Method | Result |
| --- | --- | --- |
| VoiceOver names and roles | Static review of every control; UI assertions on labels | Pass |
| Focus management on errors | Static review + validation journey test | Pass |
| Dynamic Type | Full-tree search for fixed font sizes | Pass (device-size sweep deferred) |
| Semantic colours / non-colour status | Full-tree search for hard-coded colours; review of every status style | Pass |
| 44pt targets | Full-tree search for custom control frames | Pass |
| Empty, validation, permission states | Static review + journey tests + unit tests | Pass (system prompt itself deferred) |
| Safe areas / keyboard / modal dismissal | Static review + journey tests | Pass |
| Multi-OS / light-dark / Increase Contrast / Reduce Motion / full VoiceOver runs | Requires device or configuration runs | Deferred |

## Findings

1. VoiceOver names and roles — pass. The two icon-only controls (`+` add button and
   the list-options menu in `CommitmentsHomeView`) carry explicit accessibility
   labels ("Add commitment", "List options"). Required form fields announce their
   requirement ("Name, required", "Category, required", "Type, required"). Monthly
   walkthrough answer buttons add the selected trait when chosen
   (`accessibilityAddTraits(.isSelected)`), so selection is not icon-only.
2. Focus management — pass. A failed save moves accessibility focus to the "Check
   these fields" summary header (`@AccessibilityFocusState`), which carries the
   header trait; every issue is announced in full text. Covered by
   `testSavingAnEmptyFormShowsTheValidationSummaryAndCancels`.
3. Dynamic Type — pass. No fixed `font(.system(size:))` anywhere in the tree; all
   text uses system styles (`.footnote`, `.caption`, `.secondary`) that scale.
   The largest-accessibility-size sweep with long names/notes (AC-044) needs a
   device or configured simulator run and is deferred.
4. Colours — pass. No hard-coded `Color` values anywhere. The only coloured status
   treatments (`.orange` for "amendment in progress", "Unanswered", "Needs a
   decision" in `PastAccountsView`/`MonthlyWalkthroughView`; `.red` validation
   messages in `CommitmentFormView`) always accompany full text — colour is never
   the only channel. Light/dark uses semantic styles only, so both appearances
   inherit correct system colours; a visual light/dark pass (AC-045) is deferred.
5. Tap targets — pass. No custom control frames below 44pt. The only fixed frames
   in the tree are two `Color.clear` layout spacers, not controls.
6. States — pass. Empty states use `ContentUnavailableView` with a labelled action
   ("No commitments yet" / "No matching commitments"). Permission-denied and
   not-yet-asked reminder states render as text plus an explicit action in
   Settings and first-launch setup; scheduling behaviour under denied permission
   is covered by `ReminderSyncTests`. Presenting the actual iOS permission prompt
   is deferred to the device pass. Offline/stale/sync-conflict states do not
   exist in this app (no network, single-local-store), recorded here so the gap
   reads as not-applicable rather than unchecked.
7. Modal dismissal — pass. Cancelling a dirty form asks ("Discard changes" /
   "Keep editing"); cancelling an untouched form dismisses directly. Covered by
   the journey tests.
8. First-launch form length — fixed this stage. The BL-06 reminder section pushed
   "Save and start" below the fold; the first-launch journey test now scrolls to
   it (fix shipped in Batch B). Recorded so the pattern is reused: any future
   section added above a primary action must check off-screen reachability.

## Deferred to the device pass (not blockers)

- Full VoiceOver run-through of add, edit, monthly account, history and settings
  journeys (AC-043 in full).
- Largest Dynamic Type sizes with long names/notes (AC-044).
- Light/dark, Increase Contrast, Reduce Motion and system text-size interaction
  (AC-045).
- The real iOS notification permission prompt and its denial path.
- Multi-OS-version UI verification.

These stay "Not signed off" in `PHASE-1-ACCEPTANCE-EVIDENCE.md` until the owner
runs or accepts the device pass; nothing in this audit closes them.

## Journey evidence added this stage

- `FirstLaunchJourneyUITests` (Stage 2, updated Stage 3): first-launch setup
  completes, reaches the tabs, does not return on relaunch.
- `CommitmentJourneyUITests.testAddCommitmentJourneyShowsItInTheList`: add
  journey end to end with labelled controls.
- `CommitmentJourneyUITests.testSavingAnEmptyFormShowsTheValidationSummaryAndCancels`:
  validation summary appears; modal dismissal without confirmation.
- `CommitmentJourneyUITests.testSettingsShowsReminderControlsWithTheExpectedDefaults`:
  month-end toggle on, nudge off, explicit "Turn on reminders" action present and
  no system prompt without it.
