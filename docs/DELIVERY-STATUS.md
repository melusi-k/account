# Delivery status — implementation and policy reconciliation

**Reconciled:** 10 December 2026 (SAST). **Phase 1 signed off by the owner 9 December 2026** (`phonemsg-01M9DNPG8SWSDQ0X4CTAQDZYDE`), device and multi-OS rows deferred by his choice.
**Source of truth:** merged implementation on `main`, open pull requests, current stage issues and the CI workflow. This is a point-in-time delivery ledger; exact-head CI remains authoritative for each change.

## Release policy

**Decision:** permanent GitHub Releases are deliberate milestone publications, not a side effect of merging code.

- Pull requests and ordinary pushes to `main` run validation and may upload a short-lived unsigned Sideloadly IPA Actions artifact.
- A permanent release is permitted only through a manual `workflow_dispatch` on `main`.
- The operator must supply a canonical `MAJOR.MINOR.PATCH` version and choose stable/pre-release classification.
- Publication remains downstream of build + unit/UI tests, Thread Sanitizer and IPA packaging.
- The release job alone receives `contents: write`; it validates the IPA metadata, checks tag uniqueness, and creates the tag/release against the validated workflow SHA.
- Existing releases and tags are not rewritten.

**Verification state:** the policy change of 4 December (commit `58d7d0771e8ba9e26b3952fcddfdd34c8013f06b`) is confirmed by every main run since: all four required checks pass and no release is published on push (latest: [run 47319239482](https://github.com/melusi-k/account/actions/runs/47319239482) on `cc6f211`). One end-to-end manual dispatch has been run: [run 48012294529](https://github.com/melusi-k/account/actions/runs/48012294529) dispatched the workflow on `cc6f211` on 8 December 2026 with version input 0.2.0, all five jobs passed, and it published the `v0.2.0` pre-release (build 538) with the tag, release notes and IPA. Issue #31 was closed as completed by the owner on 9 December 2026 (15:11 UTC).

## Stage status

| Stage | Tracker | Implementation present | Current state / remaining work |
|---|---|---|---|
| 1 — Core hardening | [#16](https://github.com/melusi-k/account/issues/16) | Core commitment, calendar, monthly account, history and recovery work; 27/27 core scenario rows owner-accepted automated passes | **Signed off by the owner 8 December 2026** (iMessage, 09:22: "Take this as a yes for stage 1, the explicit sign off"). Evidence-complete to the owner-accepted automated standard; the physical-device pass stays deferred by his instruction. Ready for the owner to close #16. |
| 2 — Everyday experience | [#17](https://github.com/melusi-k/account/issues/17) | First-launch setup, commitments/account/settings journeys, amendment presentation, recovery retry, list/query/grouping and UI journey coverage (#42, #44 and subsequent test work) | Tracker reconciled 8 December: the Stage 2 acceptance rows are owner-accepted automated passes. **Signed off by the owner 9 December 2026** (`phonemsg-01M9DNPG8SWSDQ0X4CTAQDZYDE`); device pass deferred. |
| 3 — Accessibility/onboarding | [#18](https://github.com/melusi-k/account/issues/18) | Reminder scheduling/UI, permission flow, accessibility audit and UI journeys (#45–#53) | AC-002, AC-003, AC-044 and AC-051 are owner-accepted passes. AC-001 and AC-043 are passed, automated, owner-accepted 9 December 2026 (8 December test work: the picker is driven to a chosen time and the saved value asserted; the monthly-account and history journeys are driven end to end with labelled controls). One named gap stays open: AC-045 (Increase Contrast and Reduce Motion; no supported CI mechanism, stays device-pass). Device/VoiceOver validation deferred, not claimed. **Signed off by the owner 9 December 2026** (`phonemsg-01M9DNPG8SWSDQ0X4CTAQDZYDE`); AC-045 deferred by his choice. |
| 4 — Financial insight and advanced money | [#19](https://github.com/melusi-k/account/issues/19) | App lock/privacy (#51); currency core and Frankfurter provider with fallback (#55, #56, #58). Monthly insights and trends landed in Phase 2 (#67, #68) with their own evidence in [PHASE-2-ACCEPTANCE.md](./PHASE-2-ACCEPTANCE.md) | Currency conversion is wired into account completion (PR #103, `d54ea64`): AC-027, AC-028, AC-029 and AC-031 are passed, automated, owner-accepted 9 December 2026 with scope notes kept (`phonemsg-01M9DB1BJWX22KA7YQJX47SH0V`); AC-030 is owner-accepted. AC-046 passed; AC-041 and AC-056 partial (device-deferred by the owner's choice). Insights/trends carry Phase 2 engine/store evidence; the Insights view itself is not exercised. **Signed off by the owner 9 December 2026** (`phonemsg-01M9DNPG8SWSDQ0X4CTAQDZYDE`). |
| 5 — Apple ecosystem extensions | [#20](https://github.com/melusi-k/account/issues/20) | Export/archive format (#57), restore and automatic backup (#59), backup settings (#63), Live Activities (#64), widgets and Watch (#65) | AC-032, AC-033, AC-034, AC-035, AC-036 and AC-037 are passed, automated, owner-accepted 9 December 2026 (AC-035's interruption path was added 8 December: an interruption before the save rolls the replace back). AC-052 widget quick actions were built and merged 9 December 2026 (PR #101, `e21aed5`): passed, automated, awaiting owner acceptance. AC-004 (onboarding backup offer) likewise (PR #100, `1b4e8c7`). Locked-state, pairing and refresh behaviour on hardware deferred (docs/WIDGETS-AND-WATCH.md); AC-053 to AC-060 deferred by the owner's choice. **Signed off by the owner 9 December 2026** (`phonemsg-01M9DNPG8SWSDQ0X4CTAQDZYDE`). |
| 6 — Integrated financial planning and budgeting | [#75](https://github.com/melusi-k/account/issues/75) | FIN-01…FIN-19 tracked in issues #76–#94 | FIN-01/PRD-002 and FIN-02/domain model were owner-approved; FIN-04 (#79), FIN-03 (#78), FIN-05 (#80) and FIN-06 (#81) are implemented and awaiting owner acceptance. FIN-07 (#82) is under review in open PR #117 (`dda1b7b`): manual income/expense/refund register, schema V5, archive format 5 and mapped tests are present. Audit dated 10 December: AC-1–AC-4 have implementation/test mappings but exact-head CI did not execute tests (simulator warm-up failed); AC-5 is partial because the financial amendment route is absent; AC-6 is partial because failure recovery and V4-to-V5 store migration are not proven. Refund over-credit/edit integrity needs correction; historical period selection is absent; transfers remain deferred to FIN-19 (#94). See [PHASE-6-ACCEPTANCE-EVIDENCE.md](./PHASE-6-ACCEPTANCE-EVIDENCE.md). PR #117 is not merge-ready. No Stage 6 owner acceptance or sign-off is inferred. |

## Open pull requests

- [PR #117 — FIN-07 manual transaction register](https://github.com/melusi-k/account/pull/117): open, not merge-ready. Audit evidence is in [PHASE-6-ACCEPTANCE-EVIDENCE.md](./PHASE-6-ACCEPTANCE-EVIDENCE.md). Exact-head run [#640](https://github.com/melusi-k/account/actions/runs/48450156146): review-rules passed; simulator warm-up failed in build-and-test and Thread Sanitizer, so the actual test steps were skipped. Do not count this run as test verification.
- Documentation reconciliation for the audit is proposed separately; it does not change application code.

## Phase 2

Phase 2 (PRs #66–#74) is merged with its own acceptance ledger, [PHASE-2-ACCEPTANCE.md](./PHASE-2-ACCEPTANCE.md): P2-AC-01…P2-AC-10 owner-accepted automated at engine/store level, with the Insights, Comparison, Coming up and Overview views not exercised. Main commit `cc6f211` is fully green. Phase 2 sign-off, like all sign-offs, is the owner's. The current main head is `c54e5bafdfea4841909ffad36605e9238ed0e821`.

## Evidence and status vocabulary

- **Implemented:** production code exists on the referenced merged main commit.
- **Automated verified:** relevant tests passed on the exact commit being assessed.
- **Owner-accepted:** the owner explicitly accepted the stated evidence standard; this does not imply device verification.
- **Device verified:** exercised on the named physical device/OS; never inferred from simulator CI.
- **Signed off / closed:** requires explicit owner decision and issue closure. It is not inferred from merged PRs or green CI.

The owner has asked that physical-device testing be deferred and not block repository implementation. Keep that follow-on work visible, but do not use it as a reason to stop code, automated tests, CI or documentation progress. Do not claim it has happened.

## Immediate delivery sequence

1. ~~Stage 1 sign-off~~ Done 8 December 2026: the owner signed off Stage 1 explicitly and closes #16 himself. ~~Owner acceptance of the ten newly mapped passes~~ Done 9 December 2026 (`phonemsg-01M9CSEJAJZ1ZB1R72N1K6N7Y2`): AC-001, AC-030, AC-032, AC-033, AC-034, AC-035, AC-036, AC-037, AC-043 and AC-061 are owner-accepted. Remaining: stage sign-offs in order, Stage 2 next. The owner closes the stage issues himself.
2. ~~Close the named Stage 3/5 test gaps~~ Done 8 December 2026 (PRs pending merge at time of writing): AC-001 (picker driven), AC-043 (labelled-control monthly-account and history journeys), AC-035 (interruption during replace). AC-045 (Increase Contrast and Reduce Motion) has no supported CI mechanism and stays device-pass.
3. ~~Owner decisions: AC-004 and AC-052~~ Decided 9 December 2026 (`phonemsg-01M9CSEJAJZ1ZB1R72N1K6N7Y2`): build both — the onboarding backup offer and the widget quick actions. Built and merged (#100, #101), awaiting owner acceptance.
4. ~~Currency wiring~~ Decided 9 December 2026 (`phonemsg-01M9D5YT46C214E9347V7JBM58`, "Wire it now") and merged as PR #103 (`d54ea64`, all checks green). AC-027, AC-028, AC-029 and AC-031 are owner-accepted as passed, automated on 9 December 2026 (`phonemsg-01M9DB1BJWX22KA7YQJX47SH0V`, "Yes"), with scope notes kept (live provider call not exercised in CI; no UI test opens the conversion details screen). Not device-verified.
5. One manual-dispatch release end-to-end (Issue #31) was run on 8 December 2026 (run 48012294529 on `cc6f211`, five jobs green, `v0.2.0` pre-release, build 538). #31 was closed as completed by the owner on 9 December 2026 (15:11 UTC); the Phase 1 sign-off does not cover it.
6. Stage 6: authorised 8 December 2026. PRD-002 (FIN-01) approved 9 December 2026 (`phonemsg-01M9CSEJAJZ1ZB1R72N1K6N7Y2`); FIN-02 (domain model) approved 9 December 2026 (`phonemsg-01M9DNYGFYZD6TPPVTMW4EXD0H`). FIN-04 (#79), FIN-03 (#78), FIN-05 (#80) and FIN-06 (#81) are implemented and await owner acceptance. FIN-07 (#82) is in PR #117 and is not merge-ready: refund integrity, historical period navigation, completed-period amendment handling, failure recovery/migration evidence and exact-head CI remain open. FIN-19 (#94) remains the dependency for transfer capture. See the Stage 6 acceptance ledger.
