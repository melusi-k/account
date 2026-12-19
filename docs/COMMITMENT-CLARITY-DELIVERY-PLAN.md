# Commitment Clarity — Delivery Plan

**Parent:** [#283](https://github.com/melusi-k/account/issues/283)  
**Workstreams:** [#284](https://github.com/melusi-k/account/issues/284), [#285](https://github.com/melusi-k/account/issues/285), [#286](https://github.com/melusi-k/account/issues/286), [#287](https://github.com/melusi-k/account/issues/287), [#288](https://github.com/melusi-k/account/issues/288)  
**Planning status:** Delivery plan drafted; unresolved Stage 0 decisions remain owner gates.  
**Scope:** Planning only. This document does not authorise implementation, schema changes, production data changes, permission changes, or merging.

## 1. Product outcome and guardrails

Account should help a person record commitments, see what is due, record what happened, and account for shared obligations. It must not become a spending tracker, scorecard, budget dashboard or judgement engine.

Non-negotiable guardrails:

- No scores, streaks, percentages, rings, dials, rankings, badges or judgemental copy.
- No inferred payment, monthly answer, reason, settlement or household agreement.
- No duplicate commitment, payment, transaction or spending actual.
- Preserve existing accounting-period boundaries, occurrence eligibility, recurrence semantics and completed monthly history.
- Local-first and private by default. Shared data is shared only through an approved household security model.
- Notifications supplement in-app information; they never become the only way to see what is due.
- Each child issue has independent acceptance evidence. The parent closes only when all in-scope child work is merged and verified on main.

## 2. Workstream map

| Issue | Outcome | Main dependency | Planned delivery order |
|---|---|---|---:|
| #284 | First-week setup checklist | First-launch state, commitment model, #158 reminder rules, FIN-15 household capability | 1 |
| #285 | One-line next due occurrence in Commitments | #158/#160 occurrence state and shared due calculation with #159 | 2 |
| #287 | Factual monthly answered comparison | #85 review engine/screen, #11/#12 history, accounting eligibility | 3 |
| #286 | Optional evidence on each payment | #158/#160 payment identity, #85 immutable review snapshot, file/privacy contract | 4 |
| #288 | Shared payer, allocations, balances and reminders | FIN-15 #90 security/sync contract and financial-domain reconciliation | 5 |

This is a dependency-led order, not a commitment to start every implementation immediately. Stage 0 design work can proceed in parallel where it does not assume unresolved domain behaviour. #288 is deliberately last for implementation because it crosses household identity, permissions, financial records, offline conflicts and notifications.

## 3. Delivery stages and gates

### Stage 0 — Product and technical contract

**Purpose:** Resolve behaviour and data ownership before code is written.

Stage 0 outputs for every child issue:

1. Approved product decisions, including explicit treatment of edge cases.
2. Domain/source-of-truth map: which existing record owns each fact.
3. UI states and navigation destinations.
4. Data lifecycle, history and deletion rules.
5. Privacy, permissions, backup/restore and offline behaviour where relevant.
6. Acceptance criteria mapped to named automated tests and manual evidence.
7. Dependencies confirmed against current `main`, not assumed from issue descriptions.
8. Explicit out-of-scope list and implementation stop conditions.

**Gate 0 exit:** Each issue has a reviewed contract; no unresolved decision can change the data model, user-visible meaning, history, privacy or financial reconciliation during implementation.

Current position:
- #284 has a detailed contract in [SETUP-CHECKLIST-CONTRACT.md](SETUP-CHECKLIST-CONTRACT.md), proposed in PR #289. Its documentation PR is still a separate review/merge item.
- #285, #286, #287 and #288 still require the decisions below. Their issue recommendations are proposals, not approved decisions.

### Stage 1 — Dependency and domain readiness

Before implementation begins, verify on `main`:

- #158/#160 expose a stable occurrence/payment state and deterministic settlement semantics.
- #159's due calculation can be reused by #285 rather than reimplemented.
- #85's monthly review model and #11/#12 history semantics support #287 and #286 without rewriting completed periods.
- The current SwiftData schema and migration policy are understood before #286 adds file references or metadata.
- FIN-15 #90 has an approved household identity, role, access revocation, audit, sync and conflict model before #288 or household-dependent #284 functionality is enabled.

**Gate 1 exit:** Every dependency is merged on main, or the dependent feature is explicitly limited to a non-blocking/deferred state. No feature may stub a second source of truth to work around a missing dependency.

### Stage 2 — Implementation, in independently reviewable slices

1. **#284 setup lifecycle and checklist**
   - Pure lifecycle resolver with injected clock/calendar/timezone.
   - First-use cohort and legacy/restore detection.
   - Persist lifecycle metadata only; derive task completion from domain/settings state.
   - Inline Commitments checklist, dismiss/reopen entry and existing-flow navigation.
   - Integrate the explicit due-morning permission path from #158.
   - Keep household task informational and non-blocking until FIN-15 is ready.
2. **#285 due-this-week read model**
   - Extract/reuse the exact eligibility, seven-local-day boundary, outstanding amount and ordering rules used by #159.
   - Add a single-line Commitments presentation and detail navigation.
   - Do not add a second scheduler or notification.
3. **#287 monthly comparison**
   - Add a presentation/read model over the existing monthly review engine.
   - Keep answered, skipped occurrence and unanswered monthly item states distinct.
   - Compare only the immediately previous comparable accounting period.
   - Freeze completed-period values and preserve amendment visibility.
4. **#286 payment evidence**
   - Add a file-reference/lifecycle layer attached to an individual payment, not a commitment or month.
   - Implement native import/preview/remove flows only after storage, file protection, backup, deletion and history amendment rules are approved.
   - Keep evidence presence separate from payment status and monthly answers.
5. **#288 shared bills**
   - Implement only after FIN-15 security/sync approval and financial reconciliation sign-off.
   - Add shared-obligation/allocation records linked to existing commitments/payments where applicable; never duplicate a commitment or actual.
   - Add explicit payer, participant shares, balances and opt-in reminders.
   - Add settlement as an explicit recorded event; never infer it from a notification or transaction match.

Each slice gets its own PR, issue links, criterion-to-test map, CI evidence and review. Prefer small PRs that can be reverted independently. Do not combine unrelated workstreams into one feature PR.

### Stage 3 — Verification and release readiness

For each issue:

- Unit tests for pure domain calculations and boundary conditions.
- Persistence/migration and relaunch tests for any new stored state.
- UI tests for primary, empty, unavailable, denied-permission and error states.
- Accessibility checks: VoiceOver, Dynamic Type, contrast, touch targets and file preview accessibility.
- Regression tests for existing commitment, payment, occurrence and monthly-account behaviour.
- Privacy checks: logs, analytics, diagnostics, file protection and access boundaries.
- Manual acceptance evidence on a real device for permission, picker, notification and file lifecycle behaviour where simulator tests cannot prove the platform behaviour.
- Verify the exact merged commit on `main`; do not close an issue based only on a feature branch or a green PR.

**Gate 3 exit:** All issue acceptance criteria have linked evidence on main; no unresolved critical/high defects; historical and financial reconciliation checks pass.

## 4. Stage 0 decision register by workstream

### #284 — First-week setup checklist

The contract is documented in [SETUP-CHECKLIST-CONTRACT.md](SETUP-CHECKLIST-CONTRACT.md). Key decisions captured there include:

- First successful app launch starts the seven-local-calendar-day window.
- Existing installs/restored commitment data are not unexpectedly enrolled.
- Completion is derived from persisted domain/settings state, never manually ticked.
- Reminder completion requires enabled preference, valid time and granted permission; denial does not block app use.
- Household setup is deferred/non-blocking until FIN-15 supplies an approved persistent model.
- Dismissal, auto-close, expiry and reopen do not reset the first-use clock.

**Remaining gate:** review and merge the documentation PR #289; implementation still requires separate authorisation.

### #285 — Due this week

Resolve before implementation:

- Confirm the exact seven-day inclusion boundary and whether “today” is included, using the same contract as #159.
- Confirm the authoritative occurrence status and outstanding-amount source for full and partial payments.
- Define deterministic tie-breaking when two occurrences share a due date.
- Define behaviour when amount or currency is absent, or an occurrence cannot be opened.
- Confirm whether tapping routes to occurrence detail or commitment detail when no occurrence detail screen exists.
- Confirm refresh triggers after payment, skip, pause, edit, timezone change and relaunch.

**Recommended direction, pending approval:** one shared due read model consumed by both #159 and #285; no second calculation in SwiftUI. Show no line when no eligible occurrence exists. Missing amount is omitted, never shown as zero.

### #286 — Payment proof

Resolve before implementation:

- Allowed file types, per-file size, attachment count and total local storage budget.
- Image downscaling/original retention and preview behaviour.
- File storage location, encryption/file protection, backup/restore and orphan cleanup.
- Behaviour when a payment, commitment or account is deleted or amended.
- Whether completed review snapshots freeze “evidence attached at completion” (recommended) and how later add/remove/replace is recorded.
- Whether attachments are available offline after restore and how missing/unreadable files are presented.
- Migration approach and compatibility with existing payment records.

**Recommended direction, pending approval:** multiple attachments per payment; local-only storage; payment-level identity; evidence presence frozen into completed review history, with current file availability shown separately. An attachment never verifies payment or changes a financial value.

### #287 — Monthly comparison

Resolve before implementation:

- Confirm “answered” means explicit saved monthly answers only; payment capture alone does not count.
- Confirm eligible denominator is each period's own eligible set.
- Define exact wording when denominators differ so counts are not presented as a like-for-like performance score.
- Confirm skipped occurrence and unanswered monthly item are distinct concepts and labels.
- Confirm display in both open and completed reviews.
- Define empty periods, no prior snapshot, late eligibility and approved amendments.

**Recommended direction, pending approval:** show “Answered X of Y”; compare against the immediately preceding accounting period only when a valid snapshot exists; list skipped and unanswered separately; live counts while open and frozen values after completion. Avoid percentage, score or judgement language.

### #288 — Shared bills

Resolve with FIN-15 #90 before implementation:

- Record shape: separate shared-obligation/allocation records linked to existing commitment/payment where applicable (recommended), not duplicate commitments.
- Actor permissions for creation, payer changes, split changes, payment records, settlement and deletion.
- Supported split types and deterministic minor-unit rounding.
- Single-currency constraint or approved cross-currency behaviour.
- Partial payments, partial settlements, refunds, credits, split changes and member departure.
- Reminder recipients, explicit opt-in, permission/quiet-hour rules and opt-out.
- Dispute/adjustment workflow and audit attribution.
- Personal-vs-shared data visibility, revocation, offline conflict and server-side authorization.
- Exact reconciliation with FIN-05–FIN-10 so allocations do not double-count ordinary spending.

**Recommended initial scope, pending owner/security approval:** one payer; explicit participating members; fixed amounts per person; equal-split helper that persists fixed amounts; partial settlement; debtor-only reminders by explicit opt-in; no interest, penalties, collections or money transfer.

## 5. Cross-workstream test strategy

| Area | Required proof |
|---|---|
| Calendar/time | Local civil-date boundaries, accounting-day periods, timezone changes, DST and month-end recurrence |
| Money | Decimal-safe arithmetic, currency identity, partial payment and exact reconciliation; no floating-point split errors |
| History | Completed period immutability, amendment trail and deterministic reconstruction |
| State | No inferred answers, payments, proof, settlements or household consent |
| Persistence | Migration, relaunch, restore, missing-file and orphan handling |
| Permissions | Explicit prompts only, denial states, opt-in and revocation |
| Privacy | Local/private by default, no sensitive file contents in logs/analytics, server authorization for shared data |
| Accessibility | VoiceOver, Dynamic Type, clear status language and minimum touch targets |
| Regression | Existing commitment list, recurrence, payment capture, monthly account and notification behaviour |

Every acceptance criterion must map to at least one automated test or a clearly identified manual/platform test. A test name alone is not evidence: the PR must link the passing run or recorded device result for the exact commit.

## 6. Stop conditions

Stop and return to product/security review if implementation discovers:

- A need to change accounting-period, recurrence, payment or monthly-answer semantics.
- A need to mutate or silently rewrite completed history.
- A need to upload personal payment evidence or share it with household members.
- A household permission, identity or sync rule not covered by FIN-15.
- An unresolved currency/rounding or transaction-reconciliation discrepancy.
- A migration that cannot preserve existing user data.
- A permission prompt that would occur without an explicit user action.

Do not solve these by adding hidden defaults or local-only temporary models.

## 7. Completion definition

The parent #283 is complete only when:

- All five child issues have approved contracts and their own implementation PRs.
- Each PR passes required CI and review; no failing or inconclusive check is waived.
- All acceptance criteria are mapped to automated/manual evidence.
- Changes are merged to `main` and verified on the exact main commit.
- Financial totals, occurrence states and completed monthly history remain correct.
- Privacy, accessibility and platform-specific behaviours are verified.
- No excluded scorecard, spending dashboard, payment processing or inferred financial state has slipped into scope.

**Planning is not implementation approval.** A separate explicit instruction is required before beginning Stage 1 code changes.
