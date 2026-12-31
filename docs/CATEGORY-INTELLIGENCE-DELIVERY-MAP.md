# Category Intelligence — delivery and PR map

Parent feature: [#257](https://github.com/melusi-k/account/issues/257)

This document is the implementation traceability index. Stage issues own scope and acceptance criteria; implementation PRs carry code and evidence. A closed planning issue or documentation PR is not evidence that feature code is complete.

## Baseline update (31 December 2026)

The 21 December baseline below is kept as history and is out of date. On `main` at `1210887`:

- SwiftData schema has reached V14 and the archive format is 11.
- #262, #263, #264 and #265 are no longer open. #266, #267 and #361 are still listed as open.
- Any remaining stage must freeze the then-current schema and archive format, not the V11/v9 named below.

## Current baseline (reviewed 21 December 2026)

Review head: `6762e219d4f41d33287d85df433ce00fc8c505ed`.

- SwiftData current schema: V11 (`AccountSchemaV11`).
- Archive current format: v9.
- Stage 2 must freeze V11 and introduce V12, with one V11→V12 migration.
- Archive v10 is the Category Intelligence format; preserve v1–v9.
- Recheck `main` immediately before implementation. If the baseline advanced, freeze the then-current schema and increment once.
- Current canonical transaction validation rejects income category IDs. Resolve this through #361 before implementing income recommendations.
- Statement Import #210 is a separate dependency for Stage 6; consume only merged main-branch contracts.
- Device-level testing remains deferred.

## Stage issues

| Stage | Issue | Purpose | Dependencies |
|---|---:|---|---|
| Product/architecture contract | #259 | Architecture, domain boundaries, privacy and test obligations | Complete |
| Backlog/verification plan | #261 | Stage decomposition and criterion-to-test plan | Complete |
| Stage 2 | #262 | V12 domain/persistence, category metadata, archive v10 | #259, #261 |
| Contract prerequisite | #361 | Resolve income/category-kind validation contract | Before income-capable #263 and dependent flows |
| Stage 3 | #263 | Deterministic local recommendation engine | #262, #361 |
| Stage 4 | #264 | Contextual review, inbox and suggestion lifecycle | #262, #263 |
| Stage 5 | #265 | Learning, rule management, suppression and category proposals | #262–#264, #361 |
| Stage 6 | #266 | Statement/CSV integration and safe inbox bulk approval | #262–#265 plus merged #210 import contract |
| Stage 7 | #267 | Quality, privacy, compatibility and release acceptance | #262–#266 and merged import contract |

## PR plan — implementation PRs are created when a real diff exists

Do not open empty or placeholder implementation PRs. Each PR must have a real branch diff, tests appropriate to its scope and a clear relationship to the parent and owning issue.

| PR slice | Owning issue | Planned content | Gate |
|---|---:|---|---|
| 2A | #262 | Freeze V11, V12 schema/current alias, V11→V12 migration, schema policy and frozen V11 hash test | Migration and shipped-store tests |
| 2B | #262 | Category metadata and validated local rules/suggestions/candidate/decision records; archive v10, restore/deletion semantics | Record, archive, restore and invalid-reference tests |
| 2C | #361 | Canonical kind/category matrix across create/update/import/restore/amendment/reporting paths | Explicit contract tests; no classifier workaround |
| 3A | #263 | Pure normalisation and stable recommendation/evidence types | Normaliser and deterministic-value tests |
| 3B | #263 | History windows, rule matching, scope precedence, recency and category-kind eligibility | Engine/window/precedence tests |
| 4A | #264 | Contextual manual-entry recommendation and recomputation | Form integration tests |
| 4B | #264 | Persistent inbox, pending candidates, lifecycle, stale revalidation and amendment routing | Lifecycle/inbox/relaunch tests |
| 5A | #265 | Exact-pattern learning and provenance | Learning tests |
| 5B | #265 | Rule management, account overrides and opt-in Do Not Suggest | Rule/suppression tests |
| 5C | #265 | Editable category proposals and separate creation/assignment approvals | Proposal/category tests |
| 6A | #266 | Recommendation integration in merged statement/CSV review contract | CSV journey and atomicity regression |
| 6B | #266 | Inbox bulk preview and independently validated, idempotent per-item writes | Partial success, retry and canonical-read tests |
| 7A | #267 | Synthetic quality dataset, precision/false-positive/coverage evaluation and confidence calibration | Reported metrics and explicit threshold approval |
| 7B | #267 | Privacy, data-flow, retention, archive and financial-integrity verification | Privacy/archive/regression evidence |
| 7C | #267 | End-to-end criterion-to-test matrix and exact-head simulator CI | Full simulator CI on candidate head |

The PR slices above are planned, not yet opened. A stage may require more than one PR; keep each PR focused and independently reviewable. A PR can close its stage issue only when the entire stage's acceptance criteria are met. Otherwise use `Refs #<issue>`.

## Relationship rules

1. Every implementation PR links **#257** and exactly one primary stage issue (or #361 for the contract prerequisite).
2. PR body contains: stage/slice, issue links, scope, acceptance criteria covered, files/components affected, test commands and results, evidence links, migration/privacy risks, dependencies and rollback considerations.
3. Use `Refs #257` and `Refs #<stage>` while work is partial. Use `Closes #<stage>` only when every acceptance criterion for that issue is complete and evidence is attached.
4. The parent #257 remains open until Stage 7 is accepted and all required PRs are merged.
5. Do not merge a downstream PR before its prerequisite contracts are merged and available on main.
6. No PR may modify frozen schema versions/hashes, bypass canonical transaction validation, auto-categorise, silently recategorise history, or send transaction data externally.
7. Statement Import retains its own atomic batch semantics. Category Suggestions inbox bulk approval is a separate per-item partial-success/idempotent flow.
8. Every stage issue must maintain a criterion-to-test/evidence mapping. Stage 7 reconciles the complete parent acceptance list against tests and evidence.
9. Synthetic fixtures only. Never place real statements or personal financial data in source, tests, logs, screenshots, CI or support artefacts.
10. CI evidence must identify the exact candidate commit. Physical-device testing is deferred and cannot be claimed as passed.

## Dependency graph

```text
#257 Parent feature
  ├── #259 Architecture contract (complete)
  ├── #261 Implementation plan (complete)
  ├── #262 Stage 2: V11 → V12 persistence foundation
  ├── #361 Income/category contract prerequisite
  ├── #263 Stage 3: recommendation engine
  │     └── #264 Stage 4: contextual review + inbox
  │            └── #265 Stage 5: learning + rules + category proposals
  │                   └── #266 Stage 6: CSV integration + inbox bulk
  │                          └── #267 Stage 7: quality/privacy/release
  └── #210 Statement Import (external dependency for #266/#267)
       └── only merged main-branch review/commit contracts may be consumed
```

#267 is the final release gate. #257 closes only after all stage issues are complete, all implementation PRs are merged, and the exact-head evidence is recorded.
