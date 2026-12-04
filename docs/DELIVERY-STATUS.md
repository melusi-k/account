# Delivery status — implementation and policy reconciliation

**Reconciled:** 4 December 2026 (SAST)  
**Source of truth:** merged implementation on `main`, open pull requests, current stage issues and the CI workflow. This is a point-in-time delivery ledger; exact-head CI remains authoritative for each change.

## Release policy

**Decision:** permanent GitHub Releases are deliberate milestone publications, not a side effect of merging code.

- Pull requests and ordinary pushes to `main` run validation and may upload a short-lived unsigned Sideloadly IPA Actions artifact.
- A permanent release is permitted only through a manual `workflow_dispatch` on `main`.
- The operator must supply a canonical `MAJOR.MINOR.PATCH` version and choose stable/pre-release classification.
- Publication remains downstream of build + unit/UI tests, Thread Sanitizer and IPA packaging.
- The release job alone receives `contents: write`; it validates the IPA metadata, checks tag uniqueness, and creates the tag/release against the validated workflow SHA.
- Existing releases and tags are not rewritten.

**Implementation update:** `.github/workflows/build-and-test.yml` was changed on 4 December (commit `58d7d0771e8ba9e26b3952fcddfdd34c8013f06b`) to require the version input and restrict publication to manual dispatch on `main`. The previous push-triggered publication path has been removed. The resulting main-branch CI run must pass before this policy change is considered validated. No release was created by this documentation/policy change.

## Stage status

| Stage | Tracker | Implementation present | Current state / remaining work |
|---|---|---|---|
| 1 — Core hardening | [#16](https://github.com/melusi-k/account/issues/16) | Core commitment, calendar, monthly account, history and recovery work; 27 core scenario rows previously recorded as owner-accepted automated passes | Engineering evidence milestone accepted under the owner's automated-evidence instruction. Issue remains open for explicit sign-off and the deferred device pass. Do not describe as formal Phase 1 closure. |
| 2 — Everyday experience | [#17](https://github.com/melusi-k/account/issues/17) | First-launch setup, commitments/account/settings journeys, amendment presentation, recovery retry, list/query/grouping and UI journey coverage | Substantial implementation merged (#42, #44 and subsequent test work). Issue remains open; reconcile remaining AC mappings and exit evidence before closure. |
| 3 — Accessibility/onboarding | [#18](https://github.com/melusi-k/account/issues/18) | Reminder scheduling/UI, permission flow, accessibility audit and UI journeys (#45–#53) | Automated coverage is in place for selected flows. Device/VoiceOver and full platform coverage remain explicitly deferred, not completed. |
| 4 — Financial insight and advanced money | [#19](https://github.com/melusi-k/account/issues/19) | App lock/privacy (#51); currency core and provider/fallback (#55, #56, #58) | Currency and app-lock implementation batches merged. Do not infer the separate monthly insights/trends work is implemented; definitions, calculation evidence and any remaining ACs need reconciliation. |
| 5 — Apple ecosystem extensions | [#20](https://github.com/melusi-k/account/issues/20) | Export/archive format (#57); restore and automatic backup proposed in #59 | #59 is open and currently fails archive automatic-backup/restore test execution. Widgets, Live Activities and Watch remain separate work; no stage completion claim. |

## Open pull requests

- [#59 — Stage 5 batch B: restore and automatic backup](https://github.com/melusi-k/account/pull/59): do not merge while the archive automatic-backup/restore tests fail. Investigate the failing tests and retain all assertions.
- [#60 — CI simulator warm-up](https://github.com/melusi-k/account/pull/60): the review-rules gate requires an issue reference and AC identifier. The PR must state the relevant delivery issue and acceptance criterion; the warm-up suite must remain discarded only as a warm-up, while the full test suites remain the gating evidence.

## Evidence and status vocabulary

- **Implemented:** production code exists on the referenced merged main commit.
- **Automated verified:** relevant tests passed on the exact commit being assessed.
- **Owner-accepted:** the owner explicitly accepted the stated evidence standard; this does not imply device verification.
- **Device verified:** exercised on the named physical device/OS; never inferred from simulator CI.
- **Signed off / closed:** requires explicit owner decision and issue closure. It is not inferred from merged PRs or green CI.

The owner has asked that physical-device testing be deferred and not block repository implementation. Keep that follow-on work visible, but do not use it as a reason to stop code, automated tests, CI or documentation progress. Do not claim it has happened.

## Immediate delivery sequence

1. Verify the new manual-only release policy on the resulting main workflow run.
2. Resolve #59's actual archive test failures; do not suppress or weaken the tests.
3. Correct #60's traceability metadata and complete its full CI.
4. Update the 62-scenario acceptance tracker and stage issues from merged PR/test evidence, distinguishing implemented, automated verified, owner-accepted, deferred device evidence and sign-off.
5. Reassess Phase 1 closure only after Stages 1–3 and the remaining approved core acceptance rows are reconciled. Stage 4/5 enhancements are not automatically prerequisites for core Phase 1 closure unless retained in the approved release scope.
