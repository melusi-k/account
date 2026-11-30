# PRD-001 — Commitments and Monthly Account

**Status:** Draft for product review — section 11 product decisions recorded by the owner 2026-11-29; implementation not authorised until reviewed
**Product name:** account (lowercase; decided by the owner 2026-11-29)
**Release:** Initial release / MVP
**Primary surface:** Commitments list, Add Commitment, Monthly Account
**Repo:** melusi-k/account (greenfield; only a README exists today)

## 0. Context

Repo description (the product brief, verbatim from melusi-k/account):

> An iOS companion app to help you easily, on a daily, record commitments, think household, car, groceries and other financial commitments, puts it into a list and once a month, gets you to account on whether the commitments have been kept, you can have once off commitments, along with recurring, you have to account.

### Central product principle

> **Accountability without judgement.**

This is the test for every product and design decision, the same way Feed Good's "relationship before reminders" gates its decisions. The app helps a person record what they committed to and face, once a month, whether they kept it. It never lectures, shames or celebrates on their behalf. The monthly account is firm — you have to account — and kind in how it asks.

What this means in practice:

- **Recording is easier than remembering.** Adding a commitment takes seconds and works the moment the thought occurs.
- **The list is the truth.** Every commitment a person has made lives in one place, current and honest.
- **The account is grounded.** The monthly review is built only from the person's own records. It invents nothing.
- **Honesty over pressure.** Missed commitments are stated plainly, without failure language, streaks or scores.
- **Private by design.** Financial commitments are personal. The app has no app-operated backend; the user may enable automatic backup to their private iCloud storage. Explain what is backed up and the privacy implications clearly.

## 1. One-line goal

Make it effortless to record financial commitments as they arise, keep them in one honest list, and account — once a month, every month — on whether they were kept.

## 2. Users and use cases

- A user thinks of a new commitment ("car insurance, due the 1st") and records it in under a minute, before they forget.
- A user with recurring household costs (rent, car payment, groceries) sees them all in one list instead of holding them in their head.
- A user makes a once-off commitment ("pay back my brother in December") alongside recurring ones and accounts for both.
- At month end, a user walks through each active commitment and answers honestly: kept, not kept or partly kept.
- A user looks back at previous months to see their real record, not a score.
- A user corrects a commitment (amount changed, commitment ended) without rewriting its history.
- A privacy-conscious user records financial commitments with no account, no network connection and no cloud sync.

## 3. Capability targets

| Capability | Eval / acceptance check | Baseline | Ship threshold | Owner / date |
| --- | --- | --- | --- | --- |
| Commitment creation | Create once-off and recurring commitments with required fields | [measure] | [target: all required-field and persistence tests pass] | [owner] / [date] |
| List accuracy | The list shows every active commitment, correctly grouped and ordered | [measure] | [target: deterministic ordering, empty and populated states pass] | [owner] / [date] |
| Recurrence correctness | Recurring commitments appear in each monthly account until ended | [measure] | [target: calendar/DST/boundary matrix passes] | [owner] / [date] |
| Monthly account flow | Walk every active commitment, record kept / not kept / partly kept, complete the month | [measure] | [target: full-flow UI tests pass; a month cannot be double-accounted] | [owner] / [date] |
| Account history | Reopen any past month's account exactly as recorded | [measure] | [target: derived-history tests pass across edits and deletes] | [owner] / [date] |
| Edit and end | Correct a commitment or end it without altering past accounts | [measure] | [target: history-integrity tests pass; deletion is explicit and confirmed] | [owner] / [date] |
| Local reminders | Monthly account prompt fires locally, works offline, degrades gracefully when denied | [measure] | [target: scheduling unit tests pass; app fully usable with permission denied] | [owner] / [date] |
| Accessibility | Primary journeys work with VoiceOver and Dynamic Type | [measure] | [target: no blocking accessibility defects] | [owner] / [date] |

## 4. Behavior changes

- **Required commitment fields:** Require a name, category and commitment type for every commitment. A once-off commitment also requires a due date. A recurring commitment requires an activation start date and a separate first due date. Amount and note remain optional. Validate required values and dates before saving, and preserve entered values when validation errors occur.
- **Possible duplicate warning:** When a user enters a commitment with the same or a very similar name to an existing commitment, identify it as a possible duplicate and warn the user. Let the user either continue creating the commitment or cancel; do not block creation or automatically merge records. A matching or similar name alone does not establish that two commitments are the same.
- **Once-off due-date eligibility:** A once-off commitment requires a due date and appears in the accounting period that contains that due date. Its creation date does not determine the accounting period. Keep the due date as the anchor for monthly-account eligibility.
- **Amount validation:** Amounts remain optional, and an explicitly entered zero is valid and distinct from leaving the amount blank. Validate decimal precision and input limits according to the selected currency; do not apply one universal decimal rule to every currency.
- **Recurring amount semantics:** A commitment's entered amount represents the amount for each scheduled occurrence, not a total for the accounting period. For a recurring commitment, calculate an accounting-period amount by summing the amounts for scheduled occurrences that fall within that period while the commitment is active and not paused. Apply the existing recurrence calendar rules, including month-end and leap-year adjustments; do not prorate amounts for partial periods or include skipped/paused occurrences. A once-off amount represents the single commitment. Amounts remain optional, and totals include only amounts that can be validly converted into the selected primary currency under the exchange-rate rules.
- **Custom category maintenance:** Users can rename and delete custom categories. Before deleting a category, require the user to reassign its active commitments to another category; do not silently move them to a default category. Preserve the category name as recorded in completed monthly-account history, even after a rename or deletion.
- **Commitments list organisation:** Group active commitments by category by default. Let users switch category grouping off and choose alphabetical, due-date or recently-added sorting. Keep the selected list presentation as a user-controlled organisation preference.
- **Accounting periods with no eligible commitments:** If a period opens with zero eligible commitments, show a clear message that there is nothing to account for. Do not create an empty monthly account or require the user to complete one; the period is treated as having nothing due. Do not start an accounting session or Live Activity, and do not send the monthly accounting reminder for that empty period. If a commitment becomes eligible later in the same period, make accounting available from that point; the user can begin the session then, and the normal session-based Live Activity rules apply. A reminder must not be sent for a period that remains empty.
- **In-progress monthly account recovery:** Save each answer immediately as the user works through a monthly account. If the user leaves before completion, preserve progress and resume at the point they left off. Let the user change any recorded answer while the account remains incomplete. Once completed, the existing confirmation and edit-history safeguards apply to reopening it.
- **Commitment findability:** Provide search by commitment name and filters for category, commitment type (once-off or recurring) and status. Search and filters help users locate records as their list grows without changing the rules for commitment eligibility or monthly accounting.
- **Calendar dates for monthly and yearly recurrence:** When a scheduled day does not exist in a target month, use that month's last valid day (for example, the 31st becomes the 30th or 28th/29th as appropriate). For a yearly recurrence anchored on 29 February, use 28 February in non-leap years. Preserve the original recurrence anchor so a shortened occurrence does not permanently shift future years or months.
- **Monthly account walkthrough order:** Present eligible commitments using the same grouping and sorting preferences selected for the commitments list.
- Treat the **commitment** as the authoritative record. Fields: name, category (four fixed starters: household, car, groceries, financial, plus user-created categories), optional amount with its own currency, kind (once-off or recurring), recurrence detail (weekly, fortnightly, monthly or yearly), activation start date, separate first due date, optional note, status (active or ended). Support multiple currencies. On first launch, default the primary display currency to the currency associated with the iPhone's device region. The user can change the primary currency at any time in Settings. Commitment amounts remain stored in their original currencies, and eligible totals are converted into the selected primary currency using exchange rates. Refresh exchange rates periodically while the app is online and attempt a fresh retrieval when the user completes a monthly account. Use cached rates only when they are no more than 24 hours old; older rates are not eligible for conversion. At monthly-account completion, snapshot the exchange rates and converted amounts used so completed historical accounts remain stable when rates later change. Preserve the original amount and currency alongside any converted value. Never silently treat an unavailable or stale rate as current; when a valid rate cannot be obtained, show the original-currency amount and omit it from converted totals.
- Support create, view, edit, end and delete with forgiving form behaviour: validation never loses entered values.
- Provide an interactive iOS home-screen widget that displays commitment names and relevant status, but never amounts or notes, and supports selected quick actions such as pausing or resuming a recurring commitment. Keep full commitment creation and editing in the app. Widget actions must use the same underlying commitment rules as the app and must not bypass required confirmations or alter completed monthly-account history.
- Provide a companion Apple Watch app in Phase 1 for viewing commitments and monthly account status. Show monthly-account progress as a count of commitments accounted for against the total eligible for that period (for example, 6 of 10), alongside the account status. The watch experience is view-only; commitment creation, editing and other management actions remain in the iPhone app and home-screen widget quick actions.
- **Once-off commitments** sit in the list until their monthly account. After the account answer is recorded, they leave the active list unless the user explicitly chooses to carry a partly kept commitment forward as a new active commitment.
- **Recurring commitments** support weekly, fortnightly, monthly and yearly frequencies. The activation start date records when the commitment becomes active; a separate first due date anchors its occurrence schedule. A new recurring commitment enters the current accounting period when it is active in time and at least one scheduled occurrence falls within that period. Otherwise, it first appears in the next relevant period. When a recurring commitment is ended, it remains in the current accounting period if it had a scheduled occurrence in that period while active; it is excluded from future periods. Users can pause a recurring commitment for a defined period and resume it later without creating a new commitment. Persist a dated pause history for each recurring commitment so its active and paused intervals can be reconstructed. A pause takes effect on its selected start date (inclusive); a resume takes effect on its selected resume date (exclusive end of the paused interval), so the commitment is active again on the resume date. An open pause remains in effect until the user resumes or ends the commitment. If the user ends a commitment while it is paused, close the open pause interval on the commitment's effective end date; the commitment remains ended and no later occurrences are eligible. If pause intervals overlap, consolidate the overlapping intervals into one continuous paused interval so no date or scheduled occurrence is counted twice. While paused, the commitment does not appear in monthly accounts and scheduled occurrences are skipped, not treated as missed. If a commitment is paused partway through an accounting period, it remains eligible for that period when at least one scheduled occurrence fell while it was active. Resuming preserves the original recurrence schedule; it does not shift the cadence based on the resume date. The dated pause history is retained for historical reconstruction, and completed monthly-account snapshots remain unchanged when later pause/resume or end events are recorded. For weekly and fortnightly commitments, the monthly account asks for one overall answer for the accounting period, rather than separate answers for each scheduled occurrence. The amount remains per occurrence: any displayed period amount is the sum of eligible scheduled occurrences in that period, even though the user records only one overall accounting answer. An optional note can explain a mixed month.
- The **monthly account** is a guided walk through every eligible commitment for the accounting period: for each, the user answers kept, not kept or partly kept, with an optional one-line note. Skipping a commitment is not allowed silently — an unanswered commitment keeps the month open. If the user misses an accounting period, preserve that period as unanswered and available to complete later. Do not invent answers, infer that commitments were not kept, or silently skip missed periods when the user returns.
- The account month runs from a **user-chosen accounting day**, default the 1st (so a user can set payday, e.g. the 25th). Periods use local civil calendar dates, not fixed 30-day intervals. Each period starts on the selected accounting day in its start month, adjusted to that month's last valid day when the selected day does not exist (for example, day 31 becomes February 28 or 29; day 30 becomes February 28 or 29; day 29 becomes February 28 in a non-leap year). The start date is inclusive. The next period starts on the corresponding adjusted accounting day in the following month, and the current period ends on the calendar day immediately before that next start date; equivalently, periods are half-open date ranges [start date, next start date), with no gaps or overlapping dates. For example, with accounting day 31, a period beginning 31 January runs through 27 February in a non-leap year, and the next period begins 28 February; the following period begins 31 March. Label each accounting period using its explicit inclusive date range, formatted with abbreviated month names (for example, “31 Jan – 27 Feb”); do not label it only by its starting or ending calendar month. If the user changes the accounting day, the new boundary takes effect from the next accounting period; the current period completes under its existing boundary. Completed historical accounts are never recalculated.
- A **local month-end notification** prompts the monthly account on the last day of the account month only when the period has eligible commitments; do not send it for a period that remains empty. The in-app monthly reminder preference defaults to **on**, and during onboarding the user chooses its reminder time. Explain what the reminder does and require a clear, affirmative in-app confirmation before requesting iOS notification permission; that confirmation is the explicit enablement action. Do not show the system permission prompt merely because the default preference is on. If the user confirms during onboarding, request iOS permission immediately after that confirmation. If the user does not confirm, do not request permission; leave the preference visible and let the user enable reminders later in Settings, where the same explanation and affirmative action precede any permission request. If iOS permission is denied or unavailable, retain the user's in-app preference but mark reminders as unavailable, explain how to change notification access in iOS Settings, and do not schedule notifications until permission is granted. The app remains usable without notifications; the account is also reachable from the list. An optional gentle mid-month "anything new to record?" nudge remains off by default.
- **Amounts are optional on every commitment** (not every commitment is money, and required amounts would make daily recording heavy). Each amount has its own currency. The primary display currency defaults on first launch to the currency associated with the iPhone's device region and can be changed in Settings; the list and monthly account convert eligible amounts into that selected currency for totals, while retaining and showing the original amount and currency. Refresh exchange rates periodically while online and attempt a fresh retrieval at monthly-account completion. Use cached rates only when they are no more than 24 hours old; older rates are not eligible for conversion. Save a snapshot of the exchange rates and converted amounts used at completion, so historical account totals do not change when rates later move. If a reliable exchange rate is unavailable, show the original amount and exclude it from the converted total. Totals say plainly that they are the user's own recorded figures, not verified transactions.
- **Answers are kept, not kept or partly kept**, each with an optional one-line note. Partly kept is stated as a fact, never scored.
- **Categories:** four fixed starters (household, car, groceries, financial) so recording works on day one with no setup, plus user-created categories.
- Edits to a commitment's details apply immediately to the current open accounting period, including changes to its name, category, amount or note. Completed accounts remain unchanged and continue to render from their stored snapshots; an edit must not rewrite a completed account.
- Past months are viewable exactly as recorded. Amounts, kept/not-kept answers (including partly kept) and notes render from the stored account, not recomputed from edited commitments.
- A completed monthly account is an immutable version. Reopening it for amendment requires explicit user confirmation and creates a new working version; never overwrite or mutate the previously completed version. Preserve every completed version as a snapshot of its recorded commitments, answers, notes and applicable converted amounts/exchange-rate data. Record each amendment event with its timestamp and the fields changed, including the prior and new values, so the correction history is inspectable. The latest completed version is the authoritative account shown by default; users can inspect earlier completed versions and their amendment history. Re-completing an amended account creates another immutable version. An unfinished amendment remains distinct from the latest completed version and does not become authoritative until completed.
- Empty states explain the value of recording a first commitment and offer a clear first action.
- Deleting a commitment requires an explicit warning and confirmation. Deletion removes it from the active list and any unfinished accounting periods, while completed monthly accounts remain unchanged and retain their recorded commitment details.

## 5. Out of scope

- Bank account linking, transaction import, or any connection to financial institutions.
- Budgeting, forecasting, savings goals, debt payoff plans or financial advice of any kind.
- Scores, streaks, badges, rankings or completion percentages on the monthly account.
- Multiple household, personal or business profiles in the MVP. The initial release has one profile per app installation; keep the model structured so multiple profiles can be introduced in a future release without making them part of the current scope.
- Mandatory account creation, general-purpose cloud sync, cross-device collaboration or sharing. Automatic backup to the user's private iCloud storage is in scope; it is a backup/recovery mechanism, not a shared or collaborative data service.
- Bill payment, payment reminders tied to real debit orders, or any claim that the app tracks real money movement.
- Remote analytics or engagement tracking. Any future measurement requires a separately approved privacy proposal (the line Feed Good drew in PRD-027).

## 6. Surfaces

- **Commitments list** — the home surface: active commitments grouped by category or kind, with totals where amounts exist, and its empty state.
- **Home-screen widgets** — users can add multiple account widgets to the iOS home screen and choose from the widget sizes/presentations supported by iOS. Widgets show commitment names and relevant status, and provide selected quick actions such as pausing or resuming recurring commitments. Do not display commitment amounts or notes. Show names and status only while the device is unlocked; while locked, show a neutral placeholder. This device-lock privacy rule applies regardless of the optional in-app lock setting. Full commitment creation and editing remain in the app. Widget data and actions must respect authoritative records and existing confirmation/history safeguards; exact action coverage and privacy presentation are acceptance/design work to define before implementation.
- **iPhone Live Activity** — provide one view-only Live Activity for the current monthly-accounting session, on the Lock Screen and Dynamic Island where supported. Start it when the user explicitly begins accounting for a period, not merely when a period opens. Keep it active if the user leaves the app while the accounting session remains incomplete, subject to iOS limits. An activity can be active for up to eight hours; if iOS ends it at that limit, do not automatically recreate it during the same session. Show the period name, session status and factual progress count (for example, “December account · In progress · 6 of 10”). Do not show commitment names, individual commitment statuses, amounts or notes, and do not provide interactive accounting or management actions. Users must open the app to take action. The Live Activity is supplementary; accounting must remain fully usable when Live Activities are disabled, unavailable, dismissed or not started. Follow iOS activity-duration, update and dismissal limits.
- **Live Activity setting** — provide an in-app on/off control so users can disable or re-enable account Live Activities independently of iOS system controls. Start a Live Activity only when the user begins a monthly accounting session, and only when enabled in account and permitted by iOS. Turning them off stops account from starting or maintaining its Live Activity; it does not affect monthly accounting or commitment records.
  In the explanatory view, provide guidance and a direct route to the relevant iOS Settings screen where the platform supports it. If iOS does not permit direct navigation to the specific control, provide clear manual navigation instructions instead.
  Make the preview tappable; tapping it opens an explanation of how Live Activities work, what information they display, and the applicable privacy behaviour. The preview remains illustrative and does not represent an active Live Activity.
  Keep the illustrative preview visible regardless of whether Live Activities are enabled in account or available through iOS. The preview is explanatory only and must not imply that an activity is currently running.
  Include a representative preview showing the accounting period name, account status and progress count. The preview must use illustrative/sample content, not expose real commitment names, individual statuses, amounts or notes.
  Show a clear status when Live Activities are unavailable because they are switched off in account or disabled/unavailable in iOS settings, and provide appropriate guidance for enabling them. Do not imply the app can override iOS system controls.
  Persist the user's on/off choice across app launches and accounting periods; do not reset the setting automatically when a new period begins.
  When the user switches this setting off, end the current Live Activity immediately; do not leave it visible until the accounting period closes. This does not alter accounting data or commitment records.
- **Apple Watch companion app** — provide a strictly view-only watch experience for commitment names and relevant status for commitments eligible for the current accounting period, plus that period's account status and progress count (commitments accounted for out of the eligible total, e.g. 6 of 10). Show the current accounting period only; previous monthly account history remains on iPhone. Do not include active commitments that are not eligible for the current period. Users cannot record kept, not kept or partly kept answers, or otherwise manage commitments, from the watch; all accounting answers and management actions take place on iPhone. Provide a simple watch-face complication showing only the current monthly account status and progress count; do not expose commitment names, amounts or notes in the complication. Cache commitment information on the watch so it remains viewable when the iPhone is unavailable; identify cached information as potentially out of date when it cannot be refreshed. Refresh automatically when possible and provide a manual refresh option. Do not display commitment amounts or notes in the watch app. Show commitment names and status only while the watch is unlocked; while locked, show a neutral placeholder.
- **Add / Edit Commitment** forms.
- **Commitment detail** — the commitment itself plus its accounting history.
- **Monthly Account** — the guided kept/not-kept walk, its completion summary, and reopenable past months.
- **Settings** — accounting day, month-end reminder time, optional mid-month nudge, currency display, data export and recovery (full archive export by default, including active and archived commitments, completed monthly accounts, notes, settings, currency preferences and exchange-rate snapshots; encrypted export by default, with an explicit unencrypted export option; restore offers distinct Replace and Merge operations, each with a pre-restore preview, archive validation and atomic application; Merge preserves existing local records and completed history, imports non-conflicting records, and requires user input for possible duplicates and settings conflicts), about. The month-end reminder time is initially selected during onboarding and remains editable here.
- Entry points between list, detail and account stay one tap, matching the navigation model the user already expects from his other apps.

## 7. Pricing

Free, local-first initial release. No subscription, account or network service is required.

## 8. Safety bar

- Never imply the app knows whether money actually moved. Amounts are user-recorded claims; present them as the user's own record, nothing more.
- No failure, guilt or pressure language anywhere: a not-kept commitment is stated as a fact, not a verdict.
- Every count, total and history entry derives from real local records. No invented progress, no synthetic backlog after time away (PRD-027's return-after-absence rule).
- The app does not transmit commitments, amounts or notes to an app-operated server or third-party analytics service. If automatic iCloud backup is enabled, account data is stored in the user's private iCloud storage; explain this clearly and provide a way to understand and manage backup availability.
- Explain deletion and its impact on history before confirmation.
- Essential actions never rely on colour alone; VoiceOver, Dynamic Type, 44pt targets, light and dark appearances all pass before ship.

## 9. Launch plan

1. Confirm the commitment data contract (required vs optional fields, recurrence model, currency handling).
2. Build SwiftData models at schema **V1 with the versioning discipline from day one**: every later model change bumps the schema version and ships an upgrade-from-previous-store test (Feed Good's missed bump in #105 crashed upgrades; the pattern is now non-negotiable).
3. Verify create, read, update, end and delete, including relationship integrity between commitments and monthly accounts.
4. Test empty, populated, long-name, no-amount, boundary-date and deletion states.
5. Test the monthly account across month boundaries (including a custom accounting day such as the 25th or 31st), DST changes, leap years and mid-month app installs.
6. Record unit, UI, simulator and physical-device evidence independently.
7. Release with the core app; ship data export/recovery in Settings at or immediately after MVP (Feed Good's portability PRD-009 pattern — archive export with a defined recovery path, never export without recovery). Also provide automatic backup to the user's private iCloud storage and explain backup status and deletion/recovery implications. A full export includes active and archived commitments, completed monthly accounts, notes, settings, currency preferences and exchange-rate snapshots. Offer encrypted export by default, protected by a user-set password required for restoration, and an explicit option to create an unencrypted export.

## 10. Engineering fundamentals carried from Feed Good

These are the core fundamentals the review of melusi-k/Feed-Good surfaced. They are the starting rules for this repo, not aspirations.

**Architecture**
- SwiftUI + SwiftData, local-first. **Minimum OS support follows decision 96:** at implementation kickoff, select the latest and immediately preceding major iOS releases, and independently the latest and immediately preceding major watchOS releases. Record the resulting concrete deployment targets in the project configuration and validate every planned capability against both supported releases before implementation. The Apple Watch companion requires a paired iPhone running a supported iOS release. No backend; no third-party dependency without the owner's explicit approval.
- XcodeGen generates the project: change `project.yml`, never edit the `.xcodeproj`.
- Feature-folder layout (`App`, `Design`, `Features/...`, `Models`, `Services`); one primary type per file; thin views with logic in testable services, models and drafts.

**Testing and CI**
- Unit tests on Swift Testing; UI tests on XCUITest.
- Required checks from the first PR: `build-and-test`, `thread-sanitizer` (unit tests under TSan), `review-rules` (rule ratchet). PRs run their mapped tests with a full-suite fallback; docs-only PRs skip macOS CI via the classifier.
- Build IPA runs on every merge to main and auto-publishes a GitHub pre-release (`build-N` IPA + checksum, notes in the What to Test / How to Test format). Unsigned; sideloaded.
- No-flakes policy: a red is root-caused, never retried green and never fixed by weakening a test or raising a timeout.
- Repo ruleset: PR required, conversation resolution on, force pushes and branch deletion blocked; the Codex review bot's threads block merge until resolved.

**Product craft**
- Numbered PRDs live in the repo (`docs/PRDS/PRD-NNN-name.md`); each carries capability targets, out of scope, safety bar and launch plan. Implementation waits for review.
- A central product principle gates every decision (section 0).
- Honest derived data only; useful empty states; no guilt mechanics.
- AGENTS.md at repo root encoding the ground truth (deployment target, SwiftData rules, concurrency and accessibility review gates) so agent-built changes land clean the first time.

## 11. Decisions (owner, 2026-11-29)

The initial five open questions from the first draft were put to the owner one at a time and resolved. Further decisions were recorded during Phase 1.

1. **Amounts: optional on every commitment.** A monthly total is shown only when amounts exist. Reason: not every commitment is money (school run, car service), and required amounts make daily recording heavy.
2. **Month boundary: a chosen accounting day, default the 1st.** Payday can be set (e.g. the 25th). Reason: household money runs on payday, not the calendar.
3. **Prompts: one month-end prompt to account, plus one optional mid-month "anything new to record?" nudge, off by default.** Reason: fits accountability without judgement, and the monthly account is the one thing that must happen.
4. **Answers: kept, not kept and partly kept, each with an optional one-line note.** Reason: groceries and bills are often half done, and a forced yes/no turns into guilt.
5. **Categories: four fixed starters (household, car, groceries, financial) plus user-created.** Reason: people can record on day one without setup. The earlier draft's "other" starter is replaced by "financial", matching the repo description.

Also decided: the product name is **account**, lowercase.

6. **Once-off commitments marked partly kept: ask the user.** After the user records "partly kept" during the monthly account, explicitly ask whether to carry the outstanding commitment forward or close it. Do not silently carry it forward or automatically close it. The December account remains an immutable record of the answer given for December. If the user chooses to carry forward, create a new active commitment for the remaining obligation; capture/confirm the amount and relevant details rather than assuming a remainder when the amount is optional. If the user chooses to close, retain the completed account history and remove the once-off commitment from the active list.

7. **Recurring frequencies: support all four in the MVP.** Weekly, fortnightly, monthly and yearly recurring commitments are in scope.

8. **Multiple recurring occurrences: one monthly summary answer.** For weekly and fortnightly commitments, the user gives one overall kept, not kept or partly kept answer for the accounting period. The account does not require a separate answer for each scheduled occurrence. The optional note can capture context about a mixed month.

9. **Recurring activation and first due date are separate.** The activation start date determines when the commitment becomes active; a separately entered first due date anchors its recurrence schedule. The first due date is not inferred from the activation date.

10. **New recurring commitments can enter the current accounting period.** Include a newly added recurring commitment in the current period when it is active in time and at least one scheduled occurrence falls within that period. Do not defer it automatically to the next period or ask the user to make a separate inclusion choice.

11. **Ending a recurring commitment preserves current-period accounting when due.** If it had a scheduled occurrence in the current accounting period while active, it remains in that period's account. Ending excludes it from future periods; it does not remove or rewrite past account records.

12. **Recurring commitments can be paused and resumed.** A user can pause a recurring commitment for a defined period and resume it later without creating a replacement commitment. While paused, it is excluded from monthly accounts and scheduled occurrences during the pause are not counted as missed. Effective dates for pause and resume preserve the timeline and existing account history.

13. **A mid-period pause does not erase earlier due activity.** If at least one scheduled occurrence fell while the commitment was active and before the pause took effect, include the commitment in that accounting period's account. Exclude occurrences during the pause; do not treat them as missed.

14. **Resuming preserves the original recurrence schedule.** A resume date does not reset or shift the weekly, fortnightly, monthly or yearly cadence. Occurrences scheduled during the pause are skipped; after resumption, the next occurrence is the next one on the original schedule.

15. **Changing the accounting day takes effect next period.** The current accounting period completes under its existing boundary. The new accounting day applies from the next period; completed historical accounts are not recalculated.

16. **Missed monthly accounts remain unanswered.** Preserve each missed accounting period as an unanswered account that the user can complete later. Do not fabricate commitment answers, assume missed commitments were not kept, or silently skip missed periods when the user returns.

17. **Commitment edits apply immediately to the current open period.** Changes to commitment details, including name, category, amount or note, take effect immediately for the current open accounting period. Completed accounts remain unchanged and render from their stored records; edits never rewrite completed history.

18. **Delete active and unfinished records, preserve completed history.** After an explicit warning and confirmation, deleting a commitment removes it from the active list and unfinished accounting periods. Completed monthly accounts and their recorded commitment details remain unchanged.

19. **Multi-currency with conversion.** Commitments may use different currencies. The user selects a primary display currency; amounts retain their original currency and are converted for combined totals using exchange rates. Preserve original amounts and currencies. If a reliable exchange rate is unavailable, show the original-currency amount and omit it from converted totals rather than inventing a value.

20. **Exchange rates are snapshotted when the monthly account is completed.** Save the rates and converted amounts used at completion so completed historical account totals remain stable when exchange rates later change.

21. **Primary currency defaults from the device region.** On first launch, use the currency associated with the iPhone's device region as the primary display currency. The user can change it at any time in Settings.

22. **Exchange rates refresh automatically when online.** Refresh rates periodically while the app is online and attempt a fresh retrieval when the user completes a monthly account. Cached rates may be used only when they are no more than 24 hours old; older rates are not eligible for conversion. The rates and converted amounts used are snapshotted at account completion.

23. **Maximum cached exchange-rate age: 24 hours.** A cached rate is eligible for conversion only when it is no more than 24 hours old. If it is older, show the original-currency amount and omit it from converted totals.

24. **Choose the monthly account reminder time during onboarding.** The user selects the local month-end reminder time during initial setup and can change it later in Settings. Do not impose a universal default time.

25. **Request notification permission when the user enables reminders.** After onboarding, explain the value of the monthly reminder and request iOS notification permission only when the user first enables reminders. Do not request permission automatically during onboarding or wait until the first reminder is due.

26. **When notification permission is denied, explain the Settings path.** Tell the user how to enable notifications in iOS Settings and mark reminders as unavailable until permission is granted. Do not add a persistent in-app reminder as a fallback.

27. **Completed monthly accounts use immutable version history.** Require explicit confirmation before reopening a completed account for amendment. Reopening creates a separate working version and never overwrites the completed version. Each completed version is an immutable snapshot. Record amendment timestamps and field-level before/after values; make prior versions and their amendment history inspectable. The latest completed version is authoritative and shown by default. Re-completing an amendment creates another immutable version; an unfinished amendment does not replace the latest completed version.

28. **Offer encrypted and unencrypted exports.** Encrypted export is the default and requires a user-set password that must be supplied to restore the archive. Also provide an explicit option to create an unencrypted export. Clearly explain the security trade-off before creating an unencrypted file; never silently downgrade an encrypted export. During restore, ask the user whether to replace existing app data or merge the archive with it. For Merge, identify likely duplicate commitments and let the user decide whether to keep the existing commitment, use the imported commitment, or keep both; do not combine records or histories automatically.

29. **Ask how to handle existing data during restore.** Before restoring an archive onto a device that already has account data, ask the user to choose Replace or Merge. Explain the consequences before proceeding; never overwrite or combine existing records without the user's explicit choice.

30. **Resolve likely duplicate commitments with the user during Merge.** Identify likely duplicates in the archive and current data, then let the user choose whether to keep the existing commitment, use the imported commitment, or keep both. Do not automatically combine commitments or their monthly histories; matching names alone do not prove that records are the same.

31. **Full account archive export.** Export the complete account record: active and archived commitments, completed monthly accounts, notes, settings, currency preferences and exchange-rate snapshots. The full archive is the default export scope; do not omit historical or configuration data needed for a faithful restore.

32. **Encrypted export password recovery: optional recovery key.** Password-only encryption remains the default. When creating an encrypted archive, offer the user the option to generate a separate recovery key. The recovery key can restore the archive if the password is forgotten; it must be shown clearly at creation and the user must be told to store it safely and separately. Do not silently enable recovery or weaken encryption. If the user does not enable or retain the recovery key, the original password remains necessary to restore the archive.

33. **Automatic iCloud backup plus clear deletion guidance.** Provide automatic backup of account data to the user's private iCloud storage. Clearly explain that deleting the app without a usable backup or export may cause data loss, make backup availability understandable to the user, and retain the full export option as an independent portable backup. iCloud backup is a backup/recovery capability, not general-purpose cloud sync or collaboration. Be transparent that enabling it stores account data in the user's iCloud storage rather than only on the device.

93. **Back up changed data with daily limits and versioned retention.** Automatic iCloud backup is opt-in and runs only while enabled. After local account data changes, mark a backup as pending and coalesce subsequent changes into the next snapshot. Create at most one successful automatic backup in any rolling 24-hour period; a failed attempt does not consume this limit. If iCloud is unavailable or storage is insufficient, retain all local data, show that the backup is pending or out of date, and retry at the next suitable background opportunity without a tight retry loop. Do not create a backup when no data has changed. Build each snapshot in a temporary location, validate its integrity and format, and promote it only after validation; never replace the last known-good backup with an incomplete or invalid snapshot. Retain the seven most recent successful daily snapshots and the latest successful snapshot from each of the four most recent completed ISO calendar weeks. A snapshot that qualifies for both daily and weekly retention is one physical copy with both retention roles. Expire snapshots only when they fall outside all applicable retention windows. On a replacement device, let the user discover and choose an available account backup during setup. Restoring remains an explicit user action; do not silently overwrite existing data.

94. **Home-screen widget shows current-period eligible commitments.** Show only commitments eligible for the current accounting period. Keep the already agreed widget quick actions limited to selected actions such as pausing and resuming recurring commitments; full creation and editing remain in the app. Continue to apply the existing widget privacy, status-only display and confirmation safeguards.

95. **Re-enabling Live Activities during an active accounting session.** If the user turns Live Activities back on while a monthly-accounting session is still in progress, start the session's single Live Activity with the latest status and progress, provided iOS supports and permits it. Explicitly re-enabling the feature overrides a prior manual dismissal for that session. Do not start an activity when no accounting session is active.

96. **Support the latest and immediately preceding major iOS and watchOS releases.** Set the MVP minimum supported versions to the latest major iOS release and the immediately preceding major release, and apply the same two-release policy to watchOS. The Apple Watch companion requires a paired iPhone running a supported iOS version. Validate individual feature availability and platform constraints against the selected minimum versions before implementation; do not assume every feature is available on both supported releases.

97. **Archive restore uses explicit, safe Replace and non-destructive Merge operations.** Before either operation, validate archive format, integrity and compatibility, then show a preview of the records and settings affected. Replace restores the archive as the new local dataset only after explicit confirmation and after creating a recoverable safety snapshot of the current local dataset. Apply Replace atomically; if it fails, restore the prior local dataset so the user is never left with a partial restore. Merge starts from the existing local dataset. Match records by stable record ID first; import non-conflicting records. A matching ID with conflicting content must not silently overwrite the local record; present the conflict for user review. Similar names with different IDs are possible duplicates, not proof of identity; let the user inspect, import or skip them. Do not automatically merge records. Preserve completed monthly accounts and all immutable versions from both sources; never replace or rewrite completed history. Preserve historical answers, notes, pause history and exchange-rate snapshots, and maintain valid relationships between commitments, accounting periods and historical answers. For conflicting account-period records, retain both source histories as distinct inspectable records and do not silently designate imported history as authoritative over local history. Existing device settings and currency preferences remain in effect by default; show imported preferences separately and let the user choose whether to apply them. Preserve category identity and historical category labels. Show a summary of additions, conflicts and skipped records before applying Merge. Both operations are all-or-nothing: on any failure, keep the original local dataset intact. Record the restore date and source archive details for traceability.

34. **iCloud backup is opt-in.** Do not enable automatic iCloud backup by default. Explain what data will be stored in the user's private iCloud storage and ask for explicit consent before enabling backup. The user can change this choice later in Settings; declining must not prevent normal app use or local export.

35. **When iCloud backup is unavailable or storage is full, pause and inform.** Keep all account data safely on-device, mark the backup as pending or out of date, and retry at the next suitable background opportunity when iCloud becomes available or has sufficient storage. A failed attempt does not consume the rolling 24-hour successful-backup limit. Never delete or alter local records because a backup failed. The app remains fully usable while backup is paused.

36. **Optional app lock with configurable timeout.** Let users enable app access protection in Settings using Face ID, Touch ID where available, or the device passcode as the system-supported fallback. When enabled, users choose the lock timing: immediately, after one minute, or after five minutes away from the app. Authentication is not mandatory by default; users can continue using the app without enabling the lock.

37. **Use the device passcode as the authentication fallback.** When app lock is enabled, if Face ID or Touch ID fails or is unavailable, allow the user to authenticate with the iPhone's device passcode through the system authentication flow. Do not create a separate app-specific passcode or custom failed-attempt lockout policy; rely on iOS authentication and its security controls.

38. **Always hide sensitive content in the iOS app switcher.** When account moves into the background, replace or obscure its visible app snapshot with a neutral privacy screen. Apply this regardless of whether the optional app lock is enabled, so commitment names, amounts and notes are not exposed in the app switcher.

39. **Single profile in MVP; leave room for multiple profiles later.** The initial release supports one profile and one commitment list/monthly account per app installation. Do not build profile switching or multiple household/business spaces into the MVP. Keep the architecture and data model sufficiently well-structured that multiple profiles can be added in a future release without requiring them now.

40. **No data sharing.** Account is a personal, single-user app in the MVP. Do not support read-only sharing, collaborative lists, invitations or shared household access. Commitment records and monthly accounts remain private to the user; any future sharing capability requires a separate product decision and privacy/permission design.


41. **Interactive home-screen widget.** Provide an iOS home-screen widget that lets users view and interact with commitments directly from the home screen, without needing to open the app. Widget data must reflect authoritative commitment records, and widget actions must follow the same product rules, required confirmations and historical-account protections as the app. Detailed widget interactions and privacy presentation must be defined in design and acceptance criteria before implementation.

42. **Widget interaction scope: selected quick actions.** The home-screen widget lets users view commitments and perform selected quick actions directly, such as pausing or resuming a recurring commitment. Full commitment creation and editing remain in the app. Widget actions must follow the same product rules, required confirmations and historical-account protections as the app; the exact action set and privacy presentation must be defined in design and acceptance criteria before implementation.


43. **Widget information display: commitment names and status.** By default, show commitment names and relevant status in the home-screen widget. Do not display commitment amounts or notes. This keeps the widget useful while withholding more sensitive financial details.


44. **Widget privacy: respect device lock.** Show commitment names and status in the home-screen widget only while the device is unlocked. While the device is locked, show a neutral placeholder instead. Apply this consistently regardless of whether the optional account app lock is enabled.


45. **Multiple home-screen widgets.** Allow users to add more than one account widget and choose among the widget sizes and presentations supported by iOS. Do not add category-specific widget filters in this Phase 1 decision.


46. **Apple Watch companion app in Phase 1.** Include a companion Apple Watch app that lets users view their commitments and monthly account status. Keep the watch experience view-only; do not add commitment creation, editing or management actions to the watch app. The iPhone app remains the primary place for managing commitments.

47. **Apple Watch information display: no amounts.** The watch app displays commitment names and relevant status, along with monthly account status, but does not display commitment amounts or notes.

48. **Apple Watch privacy: respect device lock.** Show commitment names and status in the watch app only while the Apple Watch is unlocked. While locked, show a neutral placeholder. Apply this independently of the optional account app lock on iPhone.

49. **Apple Watch offline capability: cached view-only companion.** Cache commitment information on the watch so users can view it when the iPhone is unavailable. The watch remains view-only: changes and management actions take place on iPhone. Clearly indicate when displayed cached information may be out of date because it cannot be refreshed.

50. **Apple Watch cache refresh: automatic and manual.** Refresh cached commitment information automatically when connectivity and platform conditions allow, and provide a manual refresh option on the watch. If a refresh cannot complete, retain the last available cache and indicate that it may be out of date.
51. **Apple Watch monthly account progress: status plus count.** Show the monthly account status and the number of eligible commitments already accounted for against the total eligible for that period (for example, 6 of 10). Keep this as a factual count, not a score or percentage, and do not add a kept/partly kept/not kept breakdown to the watch.

52. **Apple Watch monthly account history: current period only.** The watch app shows the current accounting period's status and progress, but does not provide previous monthly account summaries or history. Users review past accounts on iPhone.

53. **Apple Watch commitment scope: current-period eligible commitments only.** Show commitments eligible for the current accounting period; do not show other active commitments that are not yet eligible for that period.

54. **Apple Watch accounting interaction: strictly view-only.** Users cannot record kept, not kept or partly kept answers from the watch. All monthly accounting answers and commitment management actions take place on iPhone.

55. **Apple Watch complication: simple status and progress.** Provide a watch-face complication showing the current monthly account status and progress count only. Do not show commitment names, amounts or notes in the complication.

56. **Apple Watch complication refresh: change-triggered with periodic fallback.** Request a complication update when relevant account data changes, subject to watchOS scheduling and refresh limits, and use the platform's periodic refresh opportunities as a fallback. Do not promise immediate or live updates; watchOS controls when the complication is actually refreshed.

57. **Apple Watch complication privacy: respect device lock.** Show the complication's monthly account status and progress count only while the Apple Watch is unlocked. While the watch is locked, display a neutral placeholder instead. Apply this independently of the optional account app lock on iPhone.

58. **Apple Watch Smart Stack support.** In addition to the watch-face complication, provide an account widget for Apple Watch Smart Stack where supported by watchOS. It presents the same current monthly account status and progress information, follows the established Apple Watch privacy rule by showing a neutral placeholder while the watch is locked, and remains view-only.

59. **Apple Watch Smart Stack information: same as complication.** The Apple Watch Smart Stack widget shows the same compact information as the watch-face complication: current monthly account status and progress count only. Do not add commitment names, individual commitment statuses, amounts or notes to the Smart Stack widget.

60. **iPhone Live Activities: view-only.** Support an iPhone Live Activity for current monthly accounting progress on the Lock Screen and Dynamic Island where supported. The Live Activity is informational only: users cannot record commitment answers or manage commitments from it, and must open the app to take action. Its presentation must follow the product's privacy rules and avoid exposing sensitive commitment details.
61. **Live Activity information: progress and period status.** Show the current accounting period name, account status and progress count (for example, “December account · In progress · 6 of 10”). Keep the Live Activity view-only as decided; do not expose commitment names, individual statuses, amounts or notes, and do not add interactive actions.
62. **iPhone Live Activity privacy: respect device lock.** Show the Live Activity's period name, account status and progress count only while the iPhone is unlocked. While locked, show a neutral placeholder instead. Apply this independently of the optional in-app lock setting, and do not expose commitment details on the Lock Screen or Dynamic Island.
63. **iPhone Live Activity refresh: change-triggered with periodic fallback.** Request a Live Activity update when relevant monthly-account data changes, subject to iOS scheduling and update limits, and use system refresh opportunities as a fallback. Do not promise immediate or live updates; iOS controls when updates are actually delivered.
64. **One Live Activity at a time.** Maintain a single account Live Activity for the current accounting period. Do not create separate simultaneous Live Activities for different accounting periods; the product has one current period to account for.
65. **Live Activity lifecycle: start when monthly accounting begins.** Do not start a Live Activity merely because a new accounting period opens. When the user explicitly begins the monthly-accounting session for a period that has eligible commitments, start the single account Live Activity if the in-app setting is on and iOS permits it. Show the period name, in-progress status and factual progress count (for example, 0 of 10). Do not create a pending-period activity before the user starts accounting. If a period has no eligible commitments, do not create an accounting session or Live Activity. If a commitment becomes eligible later in that period, accounting can then be started normally.
66. **Live Activity completion and duration lifecycle.** When the user completes the monthly account, update the existing Live Activity with the completed status and final progress count, then end it promptly. Do not keep it active until the accounting period closes or carry it into another period. If the user leaves the app while the session is incomplete, keep the activity active subject to iOS limits. An activity can be active for up to eight hours; if iOS ends it at that limit, do not automatically recreate it during the same session. The user can resume and complete accounting in the app regardless of whether the activity remains visible.
67. **Live Activity manual dismissal: allowed during an active session.** Let users manually dismiss the current account Live Activity while a monthly-accounting session is in progress. Dismissing the Live Activity does not change commitment records, monthly-account answers or the accounting period; the user can continue accounting in the app.
68. **Respect manual Live Activity dismissal for the current accounting session.** If the user dismisses the Live Activity while a monthly-accounting session is in progress, do not recreate it during that same session, including when account data changes, the app is reopened, or the system ends it at the eight-hour active-duration limit. Dismissal affects only the presentation; it does not change the monthly account or its records. A later, separately begun accounting session may start an activity if the in-app setting and iOS permit it.
69. **Start Live Activities when a user begins accounting, subject to platform availability.** When the user explicitly begins a monthly-accounting session, start the account Live Activity if the in-app preference is on and iOS supports and permits it. Do not add a separate opt-in prompt at session start. If Live Activities are disabled or unavailable, monthly accounting remains fully usable in the app. Respect manual dismissal for the remainder of that session.

70. **In-app Live Activity on/off setting.** Let users disable or re-enable account Live Activities through an on/off setting in account, in addition to iOS system controls. Start a Live Activity when the user begins a monthly-accounting session only when the in-app setting is on and iOS permits it. Disabling Live Activities must not affect monthly accounting or commitment records.

71. **Disabling Live Activities ends the current activity immediately.** When the user switches Live Activities off in account settings, end the current Live Activity immediately. This affects only the Live Activity presentation and does not change accounting data or commitment records.

72. **Persist the Live Activity preference.** Remember the user's in-app Live Activity on/off choice across app launches and accounting periods. Do not automatically reset the preference when a new accounting period begins; starting an activity when the user begins accounting remains subject to this saved preference and iOS system controls.

73. **Explain unavailable Live Activities.** Clearly explain in account settings when Live Activities are not appearing because the in-app preference is off or iOS system settings disable or do not support them. Provide appropriate guidance for enabling them, while making clear that account cannot override iOS system controls.

74. **Show a Live Activity preview in settings.** Provide a representative preview of the account Live Activity in settings, showing the accounting period name, account status and progress count. Use illustrative/sample content rather than real account data, and do not show commitment names, individual statuses, amounts or notes in the preview.

75. **Keep the Live Activity preview visible when disabled.** Always show the illustrative Live Activity preview in account settings, including when the feature is switched off in account or unavailable through iOS. Make clear that the preview is an example and does not indicate that a Live Activity is currently running.

76. **Make the Live Activity preview tappable.** Let users tap the illustrative preview in settings to open an explanation of how Live Activities work, the information they display, and their privacy behaviour. Tapping the preview does not start or change a Live Activity.

77. **Provide a route to iOS Live Activity settings.** The Live Activity explanation should provide guidance and a direct route to the relevant iOS Settings screen where supported. If iOS does not permit direct navigation to the specific setting, provide clear manual navigation instructions. Do not imply account can change iOS-controlled permissions itself.

78. **Require structured commitment fields.** Every commitment requires a name, category and commitment type. Once-off commitments require a due date. Recurring commitments require an activation start date and a separate first due date; do not infer one date from the other. Amount and note remain optional. Validate required values and dates before saving, and do not lose entered values when validation fails.

79. **Warn but allow possible duplicate commitments.** When a user enters a commitment with the same or a very similar name to an existing commitment, show a possible-duplicate warning and let the user continue or cancel. Do not block creation or automatically merge records; similar names alone do not prove that two commitments are the same.

80. **Use the due-date period for once-off eligibility.** A once-off commitment requires a due date and appears in the accounting period containing that due date. Its creation date does not determine the accounting period.

81. **Allow zero amounts with currency-specific validation.** Amounts remain optional; an explicitly entered zero is valid and distinct from a blank amount. Apply decimal precision and input limits appropriate to the selected currency rather than a universal decimal rule.

82. **Allow custom category renaming and deletion with safeguards.** Users may rename or delete custom categories. Before deletion, require active commitments assigned to that category to be reassigned to another category. Preserve historical category names in completed monthly accounts; do not silently move active commitments to a default category.

83. **Default to category grouping with user-controlled sorting.** Group active commitments by category by default. Let users turn grouping off and sort alphabetically, by due date or by recently added.

84. **Provide commitment search and filters.** Let users search commitments by name and filter by category, commitment type and status.

85. **Use the last valid calendar day for monthly and yearly recurrence.** If a scheduled day does not exist in a target month, use that month's last valid day. A yearly recurrence anchored on 29 February occurs on 28 February in non-leap years. Preserve the original recurrence anchor so adjusted occurrences do not permanently shift the schedule.

86. **Follow the user's list order during monthly accounting.** Present eligible commitments using the same grouping and sorting preferences selected for the commitments list.

88. **Do not require an account for periods with no eligible commitments.** Show the user that there is nothing to account for; do not create an empty account or leave the period pending for confirmation. Do not start an accounting session or Live Activity, and do not send the monthly accounting reminder for a period that remains empty. If a commitment becomes eligible later in the period, make accounting available then; the user may begin the session and the normal session-based Live Activity rules apply.

90. **Default the monthly reminder preference to on, but require explicit confirmation before requesting iOS permission.** Set the in-app monthly reminder preference to on by default and let the user choose its time during onboarding. Explain the reminder and ask for a clear affirmative in-app confirmation; only that action triggers the iOS notification permission prompt, immediately after confirmation. The default-on preference alone never triggers the system prompt. If the user does not confirm during onboarding, do not request permission; they can explicitly enable reminders later in Settings after the same explanation. If iOS permission is denied or unavailable, retain the in-app preference but mark reminders unavailable, explain how to change access in iOS Settings, and do not schedule notifications until permission is granted.

91. **Keep onboarding minimal and make optional features skippable.** Require only essential setup before the user can start recording commitments, including the accounting day, primary currency and reminder time. Make optional features such as iCloud backup, app lock and Live Activities skippable; they can be enabled or configured later.

92. **Use a reputable exchange-rate provider and disclose source and date.** Obtain exchange rates from a recognised financial data provider. When users inspect converted totals, make the rate source and the date of the rate available so conversion values are transparent and traceable. Do not treat this decision as approval of a particular provider; provider selection and feasibility remain part of the pre-implementation validation.

87. **Automatically save and resume unfinished monthly accounts.** Persist each answer immediately, resume an unfinished account where the user left off, and allow answers to be changed until completion. Completed accounts remain subject to the existing explicit-reopening and edit-history safeguards.

89. **Do not require an account for periods with no eligible commitments.** When an accounting period has zero eligible commitments, show that there is nothing to account for and do not create an empty account or leave the period pending for confirmation. Do not start an accounting session or Live Activity, and do not send the monthly accounting reminder for a period that remains empty. If a commitment becomes eligible later in the period, make accounting available then; the user may begin the session and the normal session-based Live Activity rules apply.
