# PRD-001 — Commitments and Monthly Account

**Status:** Draft for product review — implementation not authorised until reviewed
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
- **Private by design.** Financial commitments are personal. Everything stays on the device.

## 1. One-line goal

Make it effortless to record financial commitments as they arise, keep them in one honest list, and account — once a month, every month — on whether they were kept.

## 2. Users and use cases

- A user thinks of a new commitment ("car insurance, due the 1st") and records it in under a minute, before they forget.
- A user with recurring household costs (rent, car payment, groceries) sees them all in one list instead of holding them in their head.
- A user makes a once-off commitment ("pay back my brother in December") alongside recurring ones and accounts for both.
- At month end, a user walks through each active commitment and answers honestly: kept or not kept.
- A user looks back at previous months to see their real record, not a score.
- A user corrects a commitment (amount changed, commitment ended) without rewriting its history.
- A privacy-conscious user records financial commitments with no account, no network connection and no cloud sync.

## 3. Capability targets

| Capability | Eval / acceptance check | Baseline | Ship threshold | Owner / date |
| --- | --- | --- | --- | --- |
| Commitment creation | Create once-off and recurring commitments with required fields | [measure] | [target: all required-field and persistence tests pass] | [owner] / [date] |
| List accuracy | The list shows every active commitment, correctly grouped and ordered | [measure] | [target: deterministic ordering, empty and populated states pass] | [owner] / [date] |
| Recurrence correctness | Recurring commitments appear in each monthly account until ended | [measure] | [target: calendar/DST/boundary matrix passes] | [owner] / [date] |
| Monthly account flow | Walk every active commitment, record kept/not kept, complete the month | [measure] | [target: full-flow UI tests pass; a month cannot be double-accounted] | [owner] / [date] |
| Account history | Reopen any past month's account exactly as recorded | [measure] | [target: derived-history tests pass across edits and deletes] | [owner] / [date] |
| Edit and end | Correct a commitment or end it without altering past accounts | [measure] | [target: history-integrity tests pass; deletion is explicit and confirmed] | [owner] / [date] |
| Local reminders | Monthly account prompt fires locally, works offline, degrades gracefully when denied | [measure] | [target: scheduling unit tests pass; app fully usable with permission denied] | [owner] / [date] |
| Accessibility | Primary journeys work with VoiceOver and Dynamic Type | [measure] | [target: no blocking accessibility defects] | [owner] / [date] |

## 4. Behavior changes

- Treat the **commitment** as the authoritative record. Fields: name, category (household, car, groceries, other — free list kept short and editable), optional amount with currency, kind (once-off or recurring), recurrence detail (e.g. monthly on a chosen day), start date, optional note, status (active or ended).
- Support create, view, edit, end and delete with forgiving form behaviour: validation never loses entered values.
- **Once-off commitments** sit in the list until their monthly account, after which they become part of that month's record and leave the active list.
- **Recurring commitments** stay in the active list and appear in every monthly account until the user ends them. Ending stops future appearances; past accounts are untouched.
- The **monthly account** is a guided walk through every active commitment: for each, the user answers kept or not kept, with an optional note. Skipping a commitment is not allowed silently — an unanswered commitment keeps the month open.
- The account follows the user's **local civil calendar month**, not a fixed 30-day interval (Feed Good learned this on its weekly reflection: calendar boundaries, not elapsed time).
- A **local notification** prompts the monthly account at month end (day and time configurable in Settings). The app is fully usable with notifications denied; the account is also reachable from the list.
- Past months are reopenable exactly as recorded. Amounts, kept/not-kept answers and notes render from the stored account, not recomputed from edited commitments.
- A past account can be **amended** only as an explicit, visible correction — the original answer and the correction both survive. (Feed Good's care-history corrections PRD-011 set this pattern: history is never silently rewritten.)
- Empty states explain the value of recording a first commitment and offer a clear first action.
- Deleting a commitment is explicit, explains what history is affected, and requires confirmation. Deleting never alters completed monthly accounts.

## 5. Out of scope

- Bank account linking, transaction import, or any connection to financial institutions.
- Budgeting, forecasting, savings goals, debt payoff plans or financial advice of any kind.
- Scores, streaks, badges, rankings or completion percentages on the monthly account.
- Mandatory account creation, cloud sync, cross-device collaboration or sharing.
- Bill payment, payment reminders tied to real debit orders, or any claim that the app tracks real money movement.
- Remote analytics or engagement tracking. Any future measurement requires a separately approved privacy proposal (the line Feed Good drew in PRD-027).

## 6. Surfaces

- **Commitments list** — the home surface: active commitments grouped by category or kind, with totals where amounts exist, and its empty state.
- **Add / Edit Commitment** forms.
- **Commitment detail** — the commitment itself plus its accounting history.
- **Monthly Account** — the guided kept/not-kept walk, its completion summary, and reopenable past months.
- **Settings** — monthly account reminder day/time, currency display, data export and recovery (see launch plan), about.
- Entry points between list, detail and account stay one tap, matching the navigation model the user already expects from his other apps.

## 7. Pricing

Free, local-first initial release. No subscription, account or network service is required.

## 8. Safety bar

- Never imply the app knows whether money actually moved. Amounts are user-recorded claims; present them as the user's own record, nothing more.
- No failure, guilt or pressure language anywhere: a not-kept commitment is stated as a fact, not a verdict.
- Every count, total and history entry derives from real local records. No invented progress, no synthetic backlog after time away (PRD-027's return-after-absence rule).
- All data stays on-device in the initial release; no transmission of commitments, amounts or notes.
- Explain deletion and its impact on history before confirmation.
- Essential actions never rely on colour alone; VoiceOver, Dynamic Type, 44pt targets, light and dark appearances all pass before ship.

## 9. Launch plan

1. Confirm the commitment data contract (required vs optional fields, recurrence model, currency handling).
2. Build SwiftData models at schema **V1 with the versioning discipline from day one**: every later model change bumps the schema version and ships an upgrade-from-previous-store test (Feed Good's missed bump in #105 crashed upgrades; the pattern is now non-negotiable).
3. Verify create, read, update, end and delete, including relationship integrity between commitments and monthly accounts.
4. Test empty, populated, long-name, no-amount, boundary-date and deletion states.
5. Test the monthly account across month boundaries, DST changes, leap years and mid-month app installs.
6. Record unit, UI, simulator and physical-device evidence independently.
7. Release with the core app; ship data export/recovery in Settings at or immediately after MVP (Feed Good's portability PRD-009 pattern — archive export with a defined recovery path, never export without recovery).

## 10. Engineering fundamentals carried from Feed Good

These are the core fundamentals the review of melusi-k/Feed-Good surfaced. They are the starting rules for this repo, not aspirations.

**Architecture**
- SwiftUI + SwiftData, local-first, minimum iOS 18. No backend; no third-party dependency without the owner's explicit approval.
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

## 11. Open questions for the owner

1. **Amounts:** is the amount first-class (monthly totals across commitments) or optional context? The brief says "financial commitments" — confirm how central the money figure is.
2. **Month boundary:** calendar month, or a user-chosen accounting day (e.g. the 25th, payday)?
3. **Account prompts:** month-end only, or also a gentle mid-month "anything new to record?" nudge?
4. **Kept or richer answers?** The brief says account on whether commitments were kept — is kept/not-kept enough, or does a commitment ever need "partially kept"?
5. **Categories:** fixed starter set (household, car, groceries, other) or user-created from the start?

Decided: the product name is **account**, lowercase (owner, 2026-11-29).
