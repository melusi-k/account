# Delivery status — implementation and policy reconciliation

**Reconciled:** 8 December 2026 (SAST)  
**Source of truth:** merged implementation on `main`, current stage issues and the CI workflow. This is a point-in-time delivery ledger; exact-head CI remains authoritative for each change.

## Release policy

**Decision:** permanent GitHub Releases are deliberate milestone publications, not a side effect of merging code.

- Pull requests and ordinary pushes to `main` run validation and may upload a short-lived unsigned Sideloadly IPA Actions artifact.
- A permanent release is permitted only through a manual `workflow_dispatch` on `main`.
- The operator must supply a canonical `MAJOR.MINOR.PATCH` version and choose stable/pre-release classification.
- Publication remains downstream of build + unit/UI tests, Thread Sanitizer and IPA packaging.
- The release job alone receives `contents: write`; it validates the IPA metadata, checks tag uniqueness, and creates the tag/release against the validated workflow SHA.
- Existing releases and tags are not rewritten.

**Verification state:** the policy change of 4 December (commit `58d7d0771e8ba9e26b3952fcddfdd34c8013f06b`) is confirmed by every main run since: all four required checks pass and no release is published on push (latest: [run 47319239482](https://github.com/melusi-k/account/actions/runs/47319239482) on `cc6f211`). What remains for Issue #31 is one end-to-end manual dispatch — an operator running the workflow with a version input and confirming the tag, release, notes and IPA. Until that dispatch has run, #31 stays open.

## Stage status

| Stage | Tracker | Implementation present | Current state / remaining work |
|---|---|---|---|
| 1 — Core hardening | [#16](https://github.com/melusi-k/account/issues/16) | Core commitment, calendar, monthly account, history and recovery work; 27/27 core scenario rows owner-accepted automated passes | Evidence-complete to the owner-accepted automated standard. Awaiting the owner's explicit stage sign-off; the physical-device pass stays deferred by his instruction. Ready to close on his word. |
| 2 — Everyday experience | [#17](https://github.com/melusi-k/account/issues/17) | First-launch setup, commitments/account/settings journeys, amendment presentation, recovery retry, list/query/grouping and UI journey coverage (#42, #44 and subsequent test work) | Tracker reconciled 8 December: the Stage 2 acceptance rows are owner-accepted automated passes. Awaiting sign-off; device pass deferred. |
| 3 — Accessibility/onboarding | [#18](https://github.com/melusi-k/account/issues/18) | Reminder scheduling/UI, permission flow, accessibility audit and UI journeys (#45–#53) | AC-002, AC-003, AC-044 and AC-051 are owner-accepted passes. Named gaps stay open: AC-001 (no test drives the picker to choose a time), AC-043 (VoiceOver monthly-account/history journeys), AC-045 (Increase Contrast and Reduce Motion). Device/VoiceOver validation deferred, not claimed. |
| 4 — Financial insight and advanced money | [#19](https://github.com/melusi-k/account/issues/19) | App lock/privacy (#51); currency core and Frankfurter provider with fallback (#55, #56, #58). Monthly insights and trends landed in Phase 2 (#67, #68) with their own evidence in [PHASE-2-ACCEPTANCE.md](./PHASE-2-ACCEPTANCE.md) | Currency engine rules are tested but conversion is not wired into account completion, so AC-027–AC-031 are partial. AC-046 passed; AC-041 and AC-056 partial (device-deferred). Insights/trends carry Phase 2 engine/store evidence; the Insights view itself is not exercised. |
| 5 — Apple ecosystem extensions | [#20](https://github.com/melusi-k/account/issues/20) | Export/archive format (#57), restore and automatic backup (#59), backup settings (#63), Live Activities (#64), widgets and Watch (#65) | AC-032, AC-033, AC-034, AC-036 and AC-037 are passed, automated, awaiting owner acceptance. AC-035 is partial (interruption during replace untested). AC-052 widget quick actions are not implemented (the widget is view-only). Locked-state, pairing and refresh behaviour on hardware deferred (docs/WIDGETS-AND-WATCH.md). |
| 6 — Integrated financial planning and budgeting | [#75](https://github.com/melusi-k/account/issues/75) | Backlog only: FIN-01…FIN-19 as issues #76–#94 | Planning epic created 6 December. Per the epic, issue creation records proposed scope and does not authorise implementation. Starts with FIN-01 (product rules and Phase 6 PRD) only on the owner's go. |

## Open pull requests

None. All 74 pull requests are merged or closed; nothing is in flight.

## Phase 2

Phase 2 (PRs #66–#74) is merged with its own acceptance ledger, [PHASE-2-ACCEPTANCE.md](./PHASE-2-ACCEPTANCE.md): P2-AC-01…P2-AC-10 owner-accepted automated at engine/store level, with the Insights, Comparison, Coming up and Overview views not exercised. Main commit `cc6f211` is fully green. Phase 2 sign-off, like all sign-offs, is the owner's.

## Evidence and status vocabulary

- **Implemented:** production code exists on the referenced merged main commit.
- **Automated verified:** relevant tests passed on the exact commit being assessed.
- **Owner-accepted:** the owner explicitly accepted the stated evidence standard; this does not imply device verification.
- **Device verified:** exercised on the named physical device/OS; never inferred from simulator CI.
- **Signed off / closed:** requires explicit owner decision and issue closure. It is not inferred from merged PRs or green CI.

The owner has asked that physical-device testing be deferred and not block repository implementation. Keep that follow-on work visible, but do not use it as a reason to stop code, automated tests, CI or documentation progress. Do not claim it has happened.

## Immediate delivery sequence

1. Owner acceptance of the six newly mapped passes (AC-032, AC-033, AC-034, AC-036, AC-037, AC-061), then stage sign-offs in order, Stage 1 first. The owner closes the stage issues himself.
2. Close the named Stage 3 test gaps: AC-001 (drive the picker), AC-043 (VoiceOver journeys), AC-045 (contrast and Reduce Motion), plus AC-035 (interruption during replace) for Stage 5.
3. Owner decisions: AC-004 (add an onboarding backup offer or move the scenario to Settings) and AC-052 (implement widget quick actions or descope to the view-only widget).
4. Wire currency conversion into account completion, or the owner reconciles AC-027–AC-031 to engine-only scope.
5. Run one manual-dispatch release to close Issue #31 end-to-end.
6. Stage 6 starts only on the owner's explicit authorisation, beginning with FIN-01 (product rules and Phase 6 PRD).
