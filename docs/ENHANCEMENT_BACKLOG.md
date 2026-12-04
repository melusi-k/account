# account — Staged Enhancement Backlog

**Purpose:** A concise, issue-linked roadmap for progressing account from the current implementation to a dependable, polished product.

**Product principle:** Accountability without judgement.

**Live implementation and release-policy ledger:** [docs/DELIVERY-STATUS.md](./DELIVERY-STATUS.md). Use that file for current merged/open work and policy state; this roadmap defines intended stage scope and exit gates.

## Delivery sequence

| Stage | GitHub issue | Focus | Exit gate |
|---|---|---|---|
| 1. Harden the core | [#16](https://github.com/melusi-k/account/issues/16) | Persistence integrity, recovery, automated regression coverage, hosted CI and acceptance-evidence accuracy | Core journey and history are safe under automated failure/recovery tests; current source, tests and evidence are reconciled. Device-level validation is a deferred follow-on gate, not a blocker to repository delivery |
| 2. Refine everyday experience | [#17](https://github.com/melusi-k/account/issues/17) | Onboarding, commitments, monthly walkthrough, history and interaction states | Users can complete the core journey without workarounds |
| 3. Accessibility and interaction quality | [#18](https://github.com/melusi-k/account/issues/18) | Settings, reminders, VoiceOver, Dynamic Type, visual/accessibility quality and device coverage | Applicable accessibility and interaction criteria pass with automated evidence (owner-accepted, 3 December 2026); device and VoiceOver passes are a deferred follow-on gate, not a blocker |
| 4. Financial insight and advanced money capabilities | [#19](https://github.com/melusi-k/account/issues/19) | Financial summaries/trends, currency conversion and privacy/app lock | Calculations and privacy behaviour are defined, validated and optional services do not block accounting |
| 5. Apple ecosystem extensions | [#20](https://github.com/melusi-k/account/issues/20) | Export/backup/restore, widgets, Live Activities and Apple Watch | Each extension passes its platform, privacy, recovery and real-device gates |

## Sequencing rules

1. Preserve the core journey as the product priority while allowing already-authorised Stage 4 and Stage 5 batches to proceed in parallel where their contracts are stable. Do not let optional work compromise or block core accounting.
2. Each stage is tracked by its GitHub issue. Keep implementation tasks, pull requests and acceptance evidence linked to that issue.
3. Existing BL work packages remain the detailed technical breakdown; the stage issues group and sequence that work rather than replace it:
   - Stage 1–2: BL-00–BL-05 and the 62-scenario Phase 1 acceptance baseline.
   - Stage 3: BL-06–BL-07.
   - Stage 4: BL-08 and BL-10, plus separately approved financial insight work.
   - Stage 5: BL-09 and BL-11–BL-13.
4. Distinguish **implemented**, **automated verified**, **acceptance verified** and **signed off**. A green CI run or merged PR alone does not establish product acceptance or release readiness.
5. Preserve the approved Phase 1 scope and product decisions. Do not introduce bank linking, payments, analytics, sharing or collaboration without a separate product decision.
6. Platform-dependent behaviour requires evidence on supported devices/OS versions. Optional features must not compromise or block the core accounting journey.
7. No release or Phase 1 sign-off is implied by this roadmap; explicit owner approval remains required.

## Current priority

**Current delivery:** Stages 1–3 remain open for evidence reconciliation and explicit closure decisions. Stage 4 has merged app-lock and currency-conversion batches; Stage 5 has merged archive export/format and has restore/automatic-backup work under review. See [the live delivery ledger](./DELIVERY-STATUS.md) for exact PRs, blockers and the release-policy state. Device-level testing remains a deferred follow-on and does not block repository implementation, automated tests or hosted CI.

## Source documents

- [Phase 1 build backlog](./BUILD_BACKLOG.md)
- [PRD-001](./PRDS/PRD-001-commitments-and-monthly-account.md)
- [Phase 1 acceptance criteria](./PRDS/PHASE-1-ACCEPTANCE-CRITERIA.md)
- [Domain model contract](./DOMAIN_MODEL_CONTRACT.md)
