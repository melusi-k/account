# Phase 1 — Interaction and Accessibility Specification

**Status:** Initial product-design draft — derived from PRD-001 and the 60-scenario acceptance matrix. Not yet owner-approved and not a final visual design or implementation specification.
**Source of truth:** [PRD-001](./PRD-001-commitments-and-monthly-account.md) and [Phase 1 acceptance criteria](./PHASE-1-ACCEPTANCE-CRITERIA.md).
**Purpose:** Define the required screen inventory, navigation, interaction patterns, system states and accessibility expectations before visual design and implementation. This document intentionally avoids inventing unresolved product behaviour.

## 1. Interaction principles

1. **Accountability without judgement.** Use plain, neutral language. Never shame, score, congratulate or moralise about an answer.
2. **The user's records are authoritative.** Do not infer payment, transaction completion or financial outcomes from external data.
3. **Preserve work.** Save in-progress answers promptly, retain form values after validation errors and confirm actions that can affect records or history.
4. **Make system limits visible.** Explain when a feature is unavailable because of iOS/watchOS permissions, scheduling or device capability. Do not imply the app can override system controls.
5. **Use native platform conventions.** Prefer standard iOS navigation, controls, date/currency entry, sheets, alerts and authentication flows. Custom presentation must retain equivalent accessibility and interaction behaviour.
6. **No hidden state.** Empty, loading, stale, offline, permission-denied, conflict and error states must be understandable without relying on colour alone.

## 2. Navigation and information architecture

### Primary iPhone destinations

| Destination | Purpose | Entry / exit |
| --- | --- | --- |
| Commitments | Authoritative active commitment list; search, filters, grouping and sorting. | Primary app destination. Opens Add/Edit and current Monthly Account. |
| Monthly Account | Current or selected unanswered accounting period; progress and per-commitment answers. | Open from Commitments or History. Return preserves unfinished progress. |
| History | Unanswered past periods, completed account versions and amendment history. | Open from primary navigation or account history affordance. Completed versions are read-only until explicit reopen. |
| Settings | Accounting day, reminders, currency, Live Activities, app lock, iCloud backup, export and restore. | Open from primary navigation. Return to prior context without losing work. |

The final tab/sidebar/navigation-control choice is a visual-design decision. The information architecture above is required; it does not prescribe a specific navigation chrome.

### Navigation safeguards

- Add/Edit and Monthly Account flows must have a clear way back without discarding entered or saved work.
- Before leaving a form with unsaved changes, explain the consequence and offer a safe way to retain or discard them.
- A completed monthly account opens in read-only mode by default. Reopening requires explicit confirmation and creates a separate working version.
- Restore is a dedicated, clearly separated Settings flow. It must not be reachable through an ambiguous destructive shortcut.
- Authentication and system permission prompts must be preceded by the in-app explanation required by the relevant product decision.

## 3. Screen and interaction inventory

| Screen / surface | Required content and controls | Required interaction / state coverage |
| --- | --- | --- |
| Onboarding | Accounting day; primary currency; reminder time; reminder explanation and affirmative confirmation; optional feature explanations. | Required setup is concise. Backup, app lock and Live Activities can be skipped. Do not request notification permission without explicit confirmation. |
| Commitments list | Active commitments; category grouping; grouping toggle; alphabetical/due-date/recently-added sort; name search; category/type/status filters; Add action. | Empty, populated, filtered-empty, search-empty and large-list states. Quick actions are limited to the accepted widget/action scope. |
| Add Commitment | Name, category, type, once-off due date or recurring activation start and first due dates, optional amount/currency and optional note. | Required-field validation, date validation, amount validation, duplicate warning with continue/cancel, keyboard/focus behaviour and save failure. Preserve valid input after errors. |
| Edit Commitment | Existing values and applicable fields; save, cancel, end and delete actions. | Explain effective-date impact where applicable. Deletion requires explicit warning/confirmation. Completed account snapshots remain unchanged. |
| Monthly Account | Inclusive period label; account status; factual progress count; eligible commitments in the selected list order; kept/not kept/partly kept answers and optional note. | Not started, in progress, resumed, completed, no eligible commitments, newly eligible commitment and persistence/recovery states. Save each answer promptly. |
| Partly Kept follow-up | Clear choice to carry a once-off commitment forward or close it. | Do not silently choose. Carry-forward requires confirmation of remaining details; closing preserves the completed answer. |
| History | Period list, unanswered missed periods, completed accounts and versions. | Distinguish unanswered, in-progress and completed. Completed version is authoritative and read-only by default. |
| Account Version Detail | Saved answers, notes, period label, totals/conversion status, version chronology and amendment history. | Inspect prior versions. Explicitly confirm reopen; show field-level before/after history; unfinished amendment is not authoritative. |
| Settings — Reminders | Preference, selected time, permission/availability status, system Settings guidance. | Default-on preference does not itself request permission. Affirmative explanation precedes the system prompt. Denied/unavailable states remain usable. |
| Settings — Currency | Primary display currency and explanation of original versus converted amounts. | Changing primary currency affects current presentation but never recalculates completed account snapshots. |
| Settings — Live Activities | On/off preference, availability explanation, illustrative preview and help route. | Preview is always illustrative, including when disabled/unavailable. Tapping explains the feature; it never starts an activity. |
| Settings — Privacy and App Lock | Optional app lock, timeout, system authentication and privacy explanation. | App-switcher neutral screen applies whether app lock is on or off. Use system authentication/passcode fallback. |
| Settings — Backup and Restore | Backup opt-in, status, last successful backup/pending state, export and Replace/Merge restore. | Explain iCloud storage and risks. Restore requires archive validation, preview, explicit confirmation and safe all-or-nothing application. |
| Home-screen Widget | Current-period eligible commitments, names/status only and selected quick actions. | Locked-device neutral placeholder must fail closed. Quick actions use authoritative data and required confirmations. Overflow and stale-state behaviour require final design. |
| Apple Watch App | Current-period eligible commitments, account status and factual progress count. | View-only. Cached data is labelled potentially out of date; manual refresh is available. No amounts or notes. |
| Watch Complication / Smart Stack | Compact current-period account status and progress count only. | Privacy-sensitive redaction follows watchOS/user settings. Refresh is opportunistic; do not promise immediate updates. |
| iPhone Live Activity | Period label, account status and progress count only. | View-only, one per active session, starts when user begins accounting, and ends promptly on completion. Dynamic Island presentation is removed on ending; the completed Lock Screen summary is dismissed after 15 minutes (Decision 100), subject to ActivityKit validation. No commitment names, amounts or notes. |

## 4. Global interaction patterns

### Forms and validation

- Label every field persistently; placeholder text is supplementary and must not be the only label.
- Indicate required versus optional fields before submission.
- Validate at the field or form level with a concise explanation of how to correct the issue.
- Move VoiceOver focus to the first invalid field or a clearly announced error summary after failed submission.
- Do not clear valid fields when another field fails validation.
- Use the system keyboard and input traits appropriate to names, notes, dates and monetary values.
- Currency entry must make the selected currency visible; do not imply all currencies share the same decimal precision.

### Confirmation and destructive actions

- Confirm delete, archive Replace, account reopen/amendment, and other actions that can remove or alter records.
- State the affected data and consequence in the confirmation.
- Use distinct primary and cancel actions; do not rely on colour alone.
- A confirmation must not be used to compensate for unclear wording or an unsafe default.
- Never silently carry forward a partly kept once-off commitment, overwrite an archive conflict, merge histories or change a completed account.

### Progress and feedback

- Present monthly-account progress as a factual count (for example, 6 of 10), not a score or percentage.
- Use concise status text alongside any icon or colour.
- A saved answer should receive unobtrusive confirmation without interrupting the walkthrough.
- Loading, save failure, offline and stale states must explain what is happening and what the user can do next.
- Do not present a partial currency total as complete; show partial/unavailable status and the reason.

## 5. State model for design coverage

Every applicable screen must be designed and reviewed for these states. Not every state applies to every surface.

| State | Expected presentation |
| --- | --- |
| Initial / not configured | Explain the next required setup step; do not show fabricated account data. |
| Empty | Explain what is empty and the next useful action; do not create placeholder records. |
| Populated | Show authoritative current data in the agreed order. |
| Search/filter empty | Explain that no records match the current search/filter and provide a clear way to reset it. |
| Loading | Show progress without blocking unrelated local functionality unnecessarily. |
| Save or operation failure | Explain that the operation did not complete; preserve local data and user-entered work. |
| Offline | Keep local commitments and accounting usable; identify network-dependent rates/backup as unavailable or pending. |
| Permission denied/unavailable | Explain the affected feature and the system Settings path; do not imply the app can grant permission. |
| Stale cached data | Label the data as potentially out of date and provide refresh where supported. |
| Conflict | Identify conflicting records and the available safe choices; no silent overwrite. |
| Locked / privacy-redacted | Show only content permitted by the validated app and OS privacy mechanism. |
| In progress | Show current period and saved progress; allow safe resume. |
| Completed | Show immutable saved result and version status; amendments require explicit reopen. |
| Partial / unavailable total | Clearly distinguish partial from complete and unavailable from zero. |
| Restore preview / applying / failed | Show scope and consequences before confirmation; on failure retain the original local dataset. |

## 6. Accessibility requirements

### Touch, layout and orientation

- Use a minimum interactive target of 44 × 44 pt where applicable, consistent with Apple's platform guidance. Where a compact platform surface cannot meet this, document the exception and provide an adequate hit area.
- Maintain sufficient spacing between adjacent actions to prevent accidental activation.
- Respect iPhone safe areas, Dynamic Island, status bar, home indicator, keyboard and system sheets.
- Respect Apple Watch display shape and system controls. Avoid placing essential content under rounded edges or system overlays.
- Support content reflow and scrolling at larger text sizes; do not clip essential actions or information.
- Do not assume a fixed screen size or a single device orientation unless the platform/design decision explicitly requires it.

### VoiceOver and assistive interaction

- Every interactive element has a meaningful accessible name, role and value.
- Reading order follows the visual and task order. Group related controls and avoid noisy repeated announcements.
- Dynamic status/progress changes are announced appropriately without repeatedly interrupting the user.
- Validation errors, duplicate warnings, restore conflicts and permission states are exposed to assistive technology.
- Do not use unlabeled icon-only controls for essential actions.
- Support system text selection, keyboard navigation and assistive input where applicable.

### Visual accessibility

- Use semantic system colours or documented semantic design tokens for light and dark appearances.
- Meet applicable contrast expectations for text, controls, separators and focus indicators.
- Never use colour as the sole indicator for kept/not kept/partly kept, status, errors, selection or permission state.
- Support Dynamic Type, Bold Text, Increased Contrast and relevant display accessibility settings.
- Respect Reduce Motion. Avoid non-essential animated transitions and never communicate state only through motion.
- Keep typography hierarchy, line spacing and information density readable at accessibility text sizes.

### Interaction accessibility

- Focus order must remain logical when sheets, alerts, validation messages and dynamic list updates appear.
- Dismissing a sheet or completing an action returns focus to a meaningful control.
- Swipe actions must have equivalent discoverable button/menu actions.
- Drag, gesture or widget quick actions must not be the only way to perform an essential operation.
- Confirmation dialogs must announce the action and consequence; destructive and cancel choices must be unambiguous.

## 7. Apple surface privacy and platform constraints

- Home-screen widgets: use the specified WidgetKit Data Protection/entitlement approach only after confirming the capability on the minimum supported OS versions; fail closed to neutral content if protection cannot be guaranteed.
- Apple Watch app: validate actual locked-state behaviour on supported watchOS releases. Do not claim an app-enforced placeholder if the platform does not expose that control.
- Watch complications and Smart Stack: mark content privacy-sensitive and test user-controlled Always-On/Hide Sensitive Complications configurations.
- Live Activities: minimise content to period label, status and progress. Locked/Always-On rendering remains subject to iOS behaviour and settings; do not promise app-forced redaction.
- App switcher: app-enforced neutral snapshot whenever the app enters the background, regardless of optional app lock.
- Test locked/unlocked, reboot-before-first-unlock, Always-On, privacy settings and all supported presentation sizes on real devices.

## 8. Open design decisions — not silently assumed

The following remain open and must be resolved in design review before implementation:

1. Final primary navigation control (tab bar, sidebar or other native pattern) and exact screen hierarchy.
2. Deterministic tie-break when multiple commitments share the selected sort value.
3. Duplicate-name similarity threshold, presentation and warning copy.
4. Exact form field order, grouping and date-picker interaction.
5. Exact pause/resume quick-action confirmation, duration input and widget action set.
6. Widget size-specific item count, ordering, truncation and overflow affordance.
7. Watch cache freshness threshold and the visual treatment of stale data.
8. Monthly-account answer interaction pattern and focus/scroll behaviour after each answer.
9. Exact partial-total presentation and disclosure hierarchy for included/excluded amounts.
10. Per-entity archive conflict resolution screens and copy.
11. Exact locked-state visual treatment for each Apple surface after platform feasibility testing.
12. Final typography, spacing, colour tokens, iconography and motion specification.

## 9. Review and completion checklist

- [ ] Every screen and state in Sections 2–5 has a reviewed design or explicit out-of-scope rationale.
- [ ] Primary journeys are mapped to the 60 acceptance scenarios.
- [ ] VoiceOver and Dynamic Type reviews are completed on supported iPhone and Watch surfaces.
- [ ] 44 × 44 pt targets, safe areas, keyboard behaviour and focus order are verified.
- [ ] Light/dark appearance, contrast, Reduce Motion and semantic colour behaviour are verified.
- [ ] Empty, loading, offline, denied, stale, conflict, partial and failure states are designed.
- [ ] Privacy behaviour is verified against actual OS/device capabilities; app-enforced and OS/user-controlled protections are clearly distinguished.
- [ ] Product owner reviews and explicitly accepts the interaction/accessibility specification.

**Approval state:** Draft only. This specification does not constitute Phase 1 sign-off or authorise implementation.


### Live Activity completion feedback
After the user completes the monthly account, show the final status and progress briefly in the ended Lock Screen presentation for the selected 15-minute dismissal window. Do not imply the activity remains active during this period. The Dynamic Island presentation ends when the activity is ended. Validate VoiceOver announcement and presentation transitions on supported devices; do not make the user depend on the Live Activity to access the completed account.
