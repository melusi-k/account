# account — Phase 1 Build Backlog

**Status:** Active delivery backlog and evidence record — reconciled 3 December 2026
**Requirements baseline:** PRD-001 and the owner-approved 62-scenario Phase 1 acceptance matrix; criterion-level results are recorded in [docs/PHASE-1-ACCEPTANCE-EVIDENCE.md](./PHASE-1-ACCEPTANCE-EVIDENCE.md)
**Active delivery:** Stage 1 remains the active delivery focus (issue #16). The core calendar, commitment, monthly-account and history work is present; PRs #21, #22 and #24–#30 have been merged. Latest main `7db49737aff18fe8cd82c5ffe40a16f469b9fa74` passed build-and-test, Thread Sanitizer, review-rules and unsigned IPA packaging in [run 46980756820](https://github.com/melusi-k/account/actions/runs/46980756820). The unsigned Sideloadly IPA artifact is available from that run. The manually dispatched milestone-release workflow was added in PR #32; no versioned GitHub Release has yet been published.
**Implementation status:** The iOS foundation, calendar/eligibility, commitment management, monthly account and history/amendment code are present, with focused tests. This is not proof that every acceptance scenario passes. Code presence is not retrospective authorisation for unapproved scope. Exact-head CI, criterion-level mapping, interruption/relaunch coverage and real-device acceptance remain separate evidence gates. No Phase 1 sign-off or release approval is implied.

## 1. Delivery objective

Deliver a local-first iPhone app that lets one person record once-off and recurring commitments, see which commitments belong to an accounting period, and complete an honest monthly account. Preserve unfinished work and immutable completed history.

**Product principle:** Accountability without judgement.

> **Staged roadmap:** See [docs/ENHANCEMENT_BACKLOG.md](./ENHANCEMENT_BACKLOG.md) for the concise five-stage delivery plan and linked GitHub issues (#16–#20). The stage issues group the existing BL work packages; they do not replace their detailed scope or acceptance criteria.

## 2. Backlog rules

1. Implement the core commitment-to-account journey before optional Apple surfaces and advanced recovery features.
2. Keep business rules in testable domain/services code; SwiftUI views remain presentation and interaction layers.
3. Build the calendar and eligibility engine as pure, deterministic logic before wiring it into screens.
4. Persist answers immediately. Never infer an answer or silently skip an eligible commitment.
5. Completed accounts are immutable snapshots. Corrections create a new working version and then a new completed version.
6. Map every implementation item to acceptance criteria and record automated/manual evidence against the exact PR head.
7. Do not weaken an accepted requirement to work around a technical limitation. Record the limitation and return for a product decision.
8. Keep feature-specific platform gates isolated. A blocked widget, Watch, Live Activity, backup or currency-provider decision must not block unrelated core work.
9. One GitHub issue represents one deliverable. PRs link to issues; do not count the same work twice.
10. No implementation starts until the owner explicitly authorises the build. No PR is merged without explicit merge authorisation.

## 3. Recommended delivery sequence

### P0 — Build foundation and technical discovery

**BL-00 — Repository and build-system baseline**
- Inspect the current repository tree, XcodeGen configuration, target structure, existing source/tests, CI workflows and required checks before creating or changing project files.
- Confirm the stable Xcode toolchain available at kickoff; re-check latest-plus-previous major iOS support policy (Decision 96) and record concrete deployment targets.
- Establish or verify SwiftUI + SwiftData, XcodeGen (project.yml is the project source of truth), Swift Testing, XCUITest, schema versioning from V1 and required CI checks.
- Add/verify root AGENTS.md with project architecture, data, concurrency, testing and accessibility rules.
- Deliverable: documented baseline and a reproducible clean build/test path.
- Acceptance mapping: PRD-001 §9–10; AC-001–AC-062 test/evidence discipline.
- Gate: do not assume any of these foundations already exist; verify them against the repository.

**BL-01 — Domain model and persistence contract**
- Define stable-ID SwiftData entities for commitments, custom categories, recurrence/pause history, accounting periods, working account sessions, answers/notes, immutable completed versions and amendment events.
- Keep source commitment records distinct from completed account snapshots.
- Store original currency/amount and local civil dates without lossy floating-point money arithmetic.
- Define relationships, delete rules, indexes, uniqueness and migration strategy; ship schema V1 and migration tests from the first persisted model.
- Deliverable: owner-approved model contract, versioned schema and round-trip/relaunch tests.
- Acceptance mapping: AC-005–AC-010, AC-011, AC-022–AC-026, AC-035–AC-037, AC-047–AC-048.

**BL-02 — Accounting calendar and eligibility engine**
- Implement deterministic accounting-period boundaries, including days 1–31, month-end clamping, accounting-day changes and continuous non-overlapping periods.
- Implement once-off due-date eligibility and recurring weekly/fortnightly/monthly/yearly occurrence generation anchored to the original first-due date.
- Implement activation, inclusive pause start, exclusive resume date, overlapping pause consolidation, end-while-paused and post-occurrence pause/end semantics.
- Determine eligibility independently of grouping/sorting.
- Treat local civil dates and time-zone/DST behaviour explicitly. The unresolved travel, DST gap/overlap and device-time-zone policy is a product gate; isolate it rather than silently choosing semantics.
- Deliverable: pure domain service plus exhaustive date-table/property tests.
- Acceptance mapping: AC-006–AC-007, AC-012–AC-019, AC-021a–AC-021b.

### P1 — Core product vertical slice

**BL-03 — Commitment creation and active list**
- Build onboarding-minimal first-use path and the Commitments home screen.
- Support once-off and recurring forms with required-field validation; optional amount and note; four starter categories plus custom categories.
- Support edit, end, delete-with-confirmation, duplicate warning/continue/cancel, custom category rename/reassignment/delete, search, filters, grouping and sorting.
- Persist changes locally and verify after relaunch.
- Deliverable: usable commitment register with empty, populated, validation and failure states.
- Acceptance mapping: AC-001, AC-004–AC-011; list organisation and findability requirements in PRD-001 §4.

**BL-04 — Monthly account eligibility and walkthrough**
- Generate the period's eligible commitment set using BL-02.
- Present commitments in the user's selected grouping/sorting order.
- Support kept, not kept and partly kept with optional note; prevent silent skipping.
- Save each answer immediately; recover unfinished sessions after navigation, termination and relaunch.
- Handle no-eligible periods and late eligibility without creating empty accounts or retroactive reminders.
- For partly kept once-off commitments, ask whether to carry forward; confirm remaining details and never infer them.
- Deliverable: complete in-progress monthly account journey.
- Acceptance mapping: AC-020–AC-026, AC-047–AC-048; relevant AC-006, AC-010, AC-021a–AC-021b.

**BL-05 — Completion, immutable history and amendments**
- Complete an account only when all eligible commitments have answers.
- Snapshot commitment details, answers, notes, period boundaries and applicable totals.
- Keep completed versions immutable when commitments are later edited, ended or deleted.
- Support explicit reopen into a separate working version; record amendment timestamp and field-level before/after values; only a newly completed version becomes authoritative.
- Preserve unanswered missed periods for later completion.
- Deliverable: reliable History and Account Detail with version/amendment tests.
- Acceptance mapping: AC-010, AC-022–AC-026, AC-035–AC-037, AC-047–AC-048; CR-08.

### P2 — Essential supporting capabilities

**BL-06 — Onboarding, settings and local reminders**
- Implement accounting-day and primary-currency setup, reminder time, reminder preference and permission explanation/affirmative confirmation.
- Schedule local month-end reminders only when the period has eligible commitments and permission is granted.
- Handle denied/unavailable permissions without blocking app use.
- Deliverable: settings persistence and notification scheduling/permission tests.
- Acceptance mapping: AC-001–AC-004 and AC-020; Decisions 24–26, 89–91.

**BL-07 — Accessibility and interaction quality**
- Implement native navigation and screen inventory from the interaction specification.
- Verify VoiceOver names/roles/focus, Dynamic Type, light/dark semantic colours, 44pt targets, keyboard/focus, safe areas and non-colour status communication.
- Test empty, loading, offline, stale, validation, permission-denied, conflict and error states.
- Deliverable: accessibility audit and UI test evidence across supported OS versions.
- Acceptance mapping: AC-043 and applicable accessibility assertions across AC-001–AC-062.

### P3 — Conditional feature work (parallel only after core contracts are stable)

**BL-08 — Currency conversion**
- Validate currency metadata/minor-unit source and select a reputable provider only after reliability and licensing/availability review.
- Implement direct/cross-rate calculation, 24-hour effective-timestamp rule, decimal arithmetic, per-line target-minor-unit rounding, partial/unavailable totals and immutable rate snapshots.
- Do not block account completion when rates are unavailable.
- Gate: provider, metadata, cross-rate path and independent rounding examples remain unresolved.
- Acceptance mapping: AC-009, AC-027–AC-031; CR-11.

**BL-09 — Export, backup and archive restore**
- Implement explicit export and encrypted archive format/versioning.
- Implement opt-in iCloud backup, coalescing, rolling 24-hour successful-backup limit, retention, integrity validation and last-known-good preservation.
- Implement archive validation, preview, Replace safety snapshot/atomic rollback, and non-destructive Merge with stable-ID matching and explicit same-ID conflict handling.
- Gate: background scheduling, archive compatibility, per-entity conflict UX and rollback feasibility require technical validation and product resolution where noted.
- Acceptance mapping: AC-032–AC-037; CR-09 and CR-10.

**BL-10 — Privacy and app lock**
- Implement neutral app-switcher presentation, optional app lock and timeout, authentication fallback and privacy states.
- Validate data protection and locked/reboot-before-first-unlock behaviour; fail closed where a surface cannot establish the required protection.
- Gate: exact supported OS/device behaviour and WidgetKit Data Protection entitlement validation.
- Acceptance mapping: AC-044–AC-046, AC-054–AC-057; CR-12.

**BL-11 — Home-screen widgets**
- Implement current-period eligible commitment presentation without amounts or notes.
- Add only the accepted quick actions, preserving confirmation and authoritative model rules.
- Validate locked-state placeholder, privacy redaction, stale data and locked-action behaviour on supported devices.
- Gate: entitlement, Data Protection and action behaviour on minimum OS versions.
- Acceptance mapping: AC-052, AC-060 and relevant privacy scenarios.

**BL-12 — Live Activities**
- Start only when the user begins an accounting session; show period/status/progress only; update with answers; end at completion; apply 15-minute Lock Screen dismissal policy.
- Handle disabled, unavailable, manually dismissed, re-enabled and eight-hour expiry paths without affecting accounting.
- Gate: ActivityKit dismissal API and exact behaviour on minimum OS versions/real devices.
- Acceptance mapping: AC-038–AC-040, AC-054; Decisions 65–77, 95, 100.

**BL-13 — Apple Watch companion**
- View-only current-period commitment names/status and account progress; never show amounts or notes.
- Implement cached/stale-state labels, refresh requests and privacy-sensitive redaction.
- Gate: supported paired-device matrix, Watch connectivity, refresh budget and actual privacy behaviour.
- Acceptance mapping: AC-041–AC-043, AC-053, AC-057–AC-060.

## 4. First end-to-end milestone

The first demonstrable vertical slice should be deliberately narrow:

1. Launch the app and create a once-off commitment with a due date in the current accounting period.
2. Relaunch and confirm the commitment is still present.
3. Open the current Monthly Account and see that commitment as eligible.
4. Record kept / not kept / partly kept and an optional note.
5. Leave and relaunch before completion; confirm the answer is retained.
6. Complete the account once all eligible commitments are answered.
7. Open History and confirm the completed snapshot is inspectable and unchanged after editing the source commitment.

This proves the central product promise end to end before recurrence breadth and companion surfaces are layered on. It does not replace the full acceptance matrix.

## 5. Cross-cutting engineering requirements

- SwiftUI + SwiftData; local-first; no app-operated backend.
- XcodeGen project generation; modify project.yml, never hand-edit generated .xcodeproj.
- Schema versioning from V1; every schema change includes upgrade-from-previous-store tests.
- Swift Testing for domain/persistence; XCUITest for critical journeys; real-device evidence for Apple surface/privacy capabilities.
- Required CI from the first implementation PR: build-and-test, thread-sanitizer, review-rules; no retry-to-green or test weakening.
- Every PR links to its backlog issue, lists mapped AC IDs, records exact-head test results and resolves review conversations.
- Keep third-party dependencies out unless explicitly approved.
- No analytics, bank linking, payments, shared profiles or collaboration in Phase 1.

## 6. Definition of Ready

A backlog item is Ready only when:
- Scope and exclusions are explicit.
- Acceptance criteria are linked by ID.
- Dependencies and unresolved decisions are listed.
- Data ownership and persistence implications are understood.
- Test approach and evidence expected are stated.
- Platform-specific claims have a validation plan.
- The item can be delivered in one focused PR without bundling unrelated work.

## 7. Definition of Done

- Implementation matches the linked acceptance criteria.
- Unit and UI tests pass on the exact final PR head; required CI checks pass.
- Persistence is verified after relaunch and relevant interruption/recovery cases.
- Accessibility and light/dark/Dynamic Type requirements are checked.
- No unresolved review findings or unexplained test failures remain.
- Manual/device evidence is attached for platform-dependent behaviour.
- Documentation and traceability are updated.
- PR is reviewed; merge occurs only with explicit owner authorisation.

## 8. Open decisions and validation gates — do not silently resolve

- Similarity threshold/matching method for duplicate warnings (AC-008).
- Equal-sort deterministic tie-break order (AC-021b / AC-048).
- Travel, DST gap/overlap and device time-zone transition semantics (AC-012–AC-016 / AC-047).
- Effective-date/correction behaviour for edits to due dates, recurrence anchors and activation dates during an open period (AC-010 / AC-016 / AC-021a).
- Recovery of unfinished monthly-account amendments after deletion/reinstallation or archive restoration (AC-025 / AC-047).
- Currency metadata, provider, rate base/quote, cross-rate selection, outage presentation and rounding examples (AC-027–AC-031).
- Archive Merge per-entity conflict UX and compatibility/rollback feasibility (AC-036).
- Watch cache freshness threshold and stale timestamp presentation (AC-042 / AC-053).
- Widget quick-action set/confirmation and visible-item overflow limits (AC-052 / AC-060).
- WidgetKit Data Protection entitlement, ActivityKit 15-minute dismissal support, Watch privacy/refresh and exact supported device/OS matrix.

These gates affect their respective work packages. They do not block BL-00 through BL-07 where no unresolved decision is required.

## 9. Current status

| Work package | Status |
| --- | --- |
| BL-00 Build foundation and discovery | Complete — XcodeGen project generation, simulator selection, hosted build/test and CI review rules verified on macOS/Linux runners |
| BL-01 Domain model and persistence contract | Owner-approved V1 contract; SwiftData V1 schema and persistence tests implemented, including rollback/failure-recovery, relationship/uniqueness integrity and file-backed container-recreation round trips; current main `2afaa7a` passed all four hosted jobs in [run 46843418527](https://github.com/melusi-k/account/actions/runs/46843418527); schema-upgrade test pending until a V2 schema exists |
| BL-02 Calendar and eligibility engine | Implementation present — period, recurrence and eligibility engine with calendar/DST and AC-015 end-while-paused tests; passed on current main `2afaa7a` in [run 46843418527](https://github.com/melusi-k/account/actions/runs/46843418527) (all four hosted jobs passed); criterion-level mapping to all of AC-006–AC-019 and AC-021a/b and the gated DST/time-zone decisions remain |
| BL-03 Commitment creation and list | Implementation present — create/edit/end, categories, validation, duplicate warning, list query/filter/sort and tests; passed on current main `2afaa7a` in [run 46843418527](https://github.com/melusi-k/account/actions/runs/46843418527) (all four hosted jobs passed); simulator screens captured by Screen captures run 46792331000 (not an acceptance sign-off); relaunch evidence for commitments and the fuzzy-duplicate product gate remain |
| BL-04 Monthly account walkthrough | Implementation present — period walkthrough, immediate answer persistence and resume, missed-period handling and once-off partial carry-forward with atomic rollback; tests passed on current main `2afaa7a` in [run 46843418527](https://github.com/melusi-k/account/actions/runs/46843418527) (all four hosted jobs passed); reminder-related late-eligibility behaviour (BL-06) and simulator/manual evidence remain |
| BL-05 Completion and immutable history | Implementation present — atomic completion, immutable snapshots, reopen/amendment flow with field-level events, Past Accounts and read-only completed detail; current main `2afaa7a` passed all four hosted jobs in [run 46843418527](https://github.com/melusi-k/account/actions/runs/46843418527); PR #21 (transaction-context isolation) and PR #22 (fresh-context recovery) are forward-reconciled with main and their new exact-head CI runs are pending. Device validation is deferred to a later pass |
| BL-06 Onboarding, settings and reminders | Not started |
| BL-07 Accessibility and interaction quality | Not started |
| BL-08 Currency conversion | Conditional / gated |
| BL-09 Export, backup and archive restore | Conditional / gated |
| BL-10 Privacy and app lock | Conditional / gated |
| BL-11 Widgets | Conditional / gated |
| BL-12 Live Activities | Conditional / gated |
| BL-13 Apple Watch companion | Conditional / gated |

**Next action (Stage 1 / Issue #16):** finish exact-head hosted CI for PRs #21 and #22 after their forward reconciliation; finish the expanded evidence audit in PR #24; validate the focused regression additions in PR #25; then address any remaining core persistence/history/calendar gaps identified by the assertions. PR #21 is 11 ahead / 0 behind current main at `6e73af4`; PR #22 is 9 ahead / 0 behind at `130f7f2`. Their new exact-head runs [46858325884](https://github.com/melusi-k/account/actions/runs/46858325884) and [46858340049](https://github.com/melusi-k/account/actions/runs/46858340049) are pending. PR #24 and #25 also require exact-head CI. Main run [46843418527](https://github.com/melusi-k/account/actions/runs/46843418527) at `2afaa7a` passed all four hosted jobs. Device-level validation is intentionally deferred and does not block current repository implementation, automated regression testing or hosted CI. PRs #21, #22, #24 and #25 remain open and unmerged. No Phase 1 sign-off is implied.

## 10. BL-05 design review update — 1 December 2026

- Reviewed the owner-updated Past Accounts / Amend / Amendment History wireframes against PRD-001, the approved acceptance matrix and the domain model contract.
- Accepted the direction: immutable historical detail, explicit reopen confirmation, visible version history and factual completion summaries.
- Clarified the key state distinction in [docs/BL-05-HISTORY-AND-AMENDMENT-FLOW.md](./BL-05-HISTORY-AND-AMENDMENT-FLOW.md): **latest completed** remains authoritative while a separate **amendment in progress** is unfinished; only atomic successful completion creates the next authoritative completed version.
- Specified the full reopen → save/resume → review → complete → inspect journey, plus append-only field-level before/after events and failure/retry expectations.
- Linked the interaction contract from the wireframe README. The original 5–6 baseline remains unchanged; the separate revision image adds the required amendment screen-state refinements.
- Added [docs/BL-05-WIREFRAME-REFINEMENTS.md](./BL-05-WIREFRAME-REFINEMENTS.md) with explicit panel-level requirements for the Past Accounts list, read-only completed detail, reopen confirmation, amendment-in-progress state, field-level history, successful completion and recoverable failure.
- The screen specification explicitly separates latest completed authority from one unfinished amendment, requires resume/idempotency, blocks completion with unanswered items and preserves the prior authoritative snapshot after failure. Amount/other fields appear in event history only where they are part of the amendable account snapshot.
- Updated the wireframe README to link both BL-05 contracts and the revision image. Reviewed the committed revision `phase-1-wireframes-5-amendment-states.png` (blob `2724ebb72dd907c01ec2804b1bddfd16db5b61f9`) against all seven required states. Panel 5.5a now correctly reads **Amendment Version 3 · Changes from Version 2**.
- **Design review accepted.** The revision visibly covers the Past Accounts split, read-only completed detail, reopen confirmation, working amendment, field-level history, successful completion and failure/interruption recovery. This records design acceptance only.
- **Implementation reconciliation — 1 December 2026:** the repository now contains BL-05 history engine/store, immutable snapshot and amendment views, plus focused history tests. The earlier “implementation not started” statement is superseded by the current status in Section 9. The transaction-context isolation hardening is proposed in [PR #21](https://github.com/melusi-k/account/pull/21) and is not yet merged or CI-verified.
- Full reopen/resume/complete/interruption/idempotency and relaunch evidence remains outstanding. Design acceptance, code presence, automated test results, real-device acceptance and Phase 1 sign-off are distinct gates.
