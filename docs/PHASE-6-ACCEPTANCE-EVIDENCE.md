# Stage 6 acceptance evidence

**Audit date:** 10 December 2026 (SAST)  
**Scope audited:** FIN-07, issue [#82](https://github.com/melusi-k/account/issues/82), implementation PR [#117](https://github.com/melusi-k/account/pull/117)  
**Audited head:** `dda1b7b0c1f5f9d1f5267c352b854166ea028b86` (`fin07/transactions`)  
**Status:** implementation present; automated evidence mapped; CI execution and several acceptance requirements remain incomplete. No owner acceptance or sign-off is implied.

## FIN-07 — Manual financial transaction register (#82)

### Scope audit

Implemented in PR #117:
- Manual income, expense and refund records; no bank connection is required.
- Description, positive decimal-safe amount, currency, date, category where required, optional note.
- Period pair derived from the movement's date and configured accounting day.
- Open-period create, edit and delete operations, with actuals recalculated from stored movements.
- Type, category and text filters in the register service; current-period register view.
- Income-event and commitment links; refund-to-expense links.
- Duplicate warning without automatic merge.
- Schema V5 defaulted description field and archive format 5, with archive export/replace/merge coverage.

Not complete or deferred:
- **Transfer capture is refused** until financial accounts are available (FIN-19, #94). The UI does not offer Transfer. This is an explicit dependency, not delivered FIN-07 functionality.
- **Historical period navigation is absent from the UI.** The service can query a supplied period, but the view always selects the current period from today's date. Issue #82 calls for filtering by period.
- Completed-period transaction corrections are rejected with an instruction to use an amendment, but a financial transaction amendment/audit route is not implemented in this PR.
- Refund integrity is incomplete: multiple refunds can exceed the original expense, and an expense with refunds can be edited in ways that invalidate the linked refunds.
- File-backed relaunch and archive recovery are tested; interrupted write/failure recovery and a real V4-to-V5 existing-store migration are not demonstrated by the new tests.

### Acceptance criteria mapping

| Issue #82 criterion | Implementation and test mapping | Audit disposition |
|---|---|---|
| AC-1 — Manual income and expense capture without bank connectivity | `TransactionManagement.create`; `TransactionTests.aMovementIsRecordedByHandWithNothingElseAttached`. Tests assert no account/import/conversion dependency. | **Implemented; test mapped.** Transfer is excluded pending #94. |
| AC-2 — Required fields and currency validation | `TransactionRules`, `TransactionCopy.amount`; `everyRequiredFieldIsNamedRatherThanDefaulted`; `anArchivedCategoryCannotTakeANewMovement`. | **Implemented; test mapped.** Currency precision validation is exercised at the amount parser boundary. |
| AC-3 — Correct accounting-period assignment | `TransactionRules.period`; `thePeriodComesFromTheMovementsOwnDate`; `aRedatedMovementMovesToItsNewPeriod`. | **Implemented; test mapped.** Service-level period query exists; historical period selection is missing from the UI. |
| AC-4 — Open-period edits/deletions update actuals | `TransactionManagement.update/delete/actuals`; `editsAndDeletionsMoveTheActuals`. | **Implemented; test mapped.** Refund-linked edit integrity needs correction before acceptance. |
| AC-5 — Completed-period corrections use explicit amendment/audit rules | `aClosedPeriodRefusesCorrectionsAndNewMovements` proves direct create/edit/delete are refused. | **Partial / not passed.** No financial transaction amendment workflow or amendment evidence is delivered here. |
| AC-6 — Data survives relaunch and failure recovery | `movementsSurviveRelaunch`; archive tests `exportCarriesTheRegisterAndItsLinks`, `aRegisterThatDoesNotHoldTogetherIsRejected`, `replaceMakesTheRegisterMatchTheArchive`, `aBackupFromBeforeMovementsHadDescriptionsStillRestores`, `aBackupFromBeforeMovementsExistedLeavesTheRegisterInPlace`, `mergeAddsTheRegisterOnceAndIsIdempotent`. | **Partial.** Relaunch and archive round-trip/backward-compatibility coverage exists. Failure recovery and V4-to-V5 migration from an existing persisted store are not proven. |

### Defects and required follow-up

1. **Refund integrity — required before merge.** Validate that cumulative refunds against an expense never exceed its amount. When an expense has refunds, prevent amount, currency, category or other edits that would invalidate those links, or implement a safe atomic reconciliation rule. Add tests for multiple refunds, over-refund, reducing the expense below refunded value, and changing category/currency while refunds exist.
2. **Period navigation — required to satisfy issue scope.** Add an explicit accounting-period selector (or an equivalent period filter) and tests proving historical records can be browsed without changing their stored period.
3. **Completed-period amendments — product decision/dependency required.** Do not mark AC-5 passed on the basis of refusal alone. Implement the approved financial amendment/audit path or explicitly split and defer the capability with owner approval and a linked issue.
4. **Failure recovery and migration — required evidence.** Add a controlled failure/reopen test for transaction writes and a migration test starting from a V4 store containing existing records, opening under V5 and asserting existing data remains intact and the new description defaults safely.
5. **Transfers — deferred to FIN-19 (#94).** Keep this visible in the tracker and do not describe transfer support as shipped by FIN-07.

### CI evidence for audited head

Workflow run [#640](https://github.com/melusi-k/account/actions/runs/48450156146), commit `dda1b7b0c1f5f9d1f5267c352b854166ea028b86`:
- `review-rules`: passed.
- `build-and-test`: simulator warm-up failed; build/test step was skipped.
- `thread-sanitizer`: simulator warm-up failed; sanitizer step was skipped.

**Therefore no test execution result is available for this exact head.** The presence of test source is not a passing CI result. Re-run CI after the implementation corrections; record the final exact-head result here before merge.

### Acceptance state

- Implementation: **substantially present, not complete against issue scope**.
- AC-1 to AC-4: **implementation and test mappings present; CI execution pending**.
- AC-5: **partial; amendment workflow missing**.
- AC-6: **partial; failure recovery and schema migration evidence missing**.
- Owner acceptance: **not recorded**.
- Device verification: **not performed; remains deferred under the existing project instruction**.
- Merge recommendation: **hold PR #117** until refund integrity and the agreed scope disposition are resolved, then re-run exact-head CI.
