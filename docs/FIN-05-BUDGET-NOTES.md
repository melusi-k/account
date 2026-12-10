# FIN-05 — budget implementation notes

Implementation of issue [#80](https://github.com/melusi-k/account/issues/80) against the approved domain model (FIN-02, `docs/FINANCIAL-DOMAIN-MODEL.md` sections 5.4, 5.5, 7 and 8) and PRD-002 rules 4.3 and 4.4. These notes record the decisions the code makes where the model states a rule but not a mechanism. Nothing here changes an approved rule.

## Records and schema

- `BudgetRecord` (5.4) and `BudgetAllocationRecord` (5.5) are new record types in `AccountSchemaV4`, added with a lightweight migration from `AccountSchemaV3`. The `AccountCurrentSchema` alias introduced in FIN-03 moved to V4 with one line.
- The period pair is the budget's identity. `openBudget` returns the period's existing budget instead of creating a second one, so "one budget per period" holds without a uniqueness failure at runtime.

## Decisions

- **A plan opens explicitly.** Nothing creates a budget as a side effect of showing the screen: the user presses "Start this period's plan". A period with a completed monthly account refuses a new plan.
- **An allocation is an intention.** It creates no transaction and moves no money, and it never appears in received or actual totals. A category with no allocation is unplanned, which is not a planned zero.
- **The currency assumption cannot change silently.** When the period's expected income is recorded in exactly one currency, an allocation in another is refused. With several expected currencies, each is allowed. With none recorded yet, the first allocation sets the assumption and later ones must match it. Nothing is converted at this layer.
- **Planning more than expected is allowed and stated.** No clamp, no error: the summary reports a negative unallocated amount and a neutral sentence that more is planned than expected (rule 4.4, contract C1).
- **Unallocated is unavailable, with the reason, when it cannot be worked out.** No expected income for the period gives "No expected income is recorded for this period." It is never shown as zero and never as a negative guess (contract C2).
- **Committed obligations are a named seam, not a guess.** `BudgetManagement.committedObligations` reports a real zero when nothing is due in the period, and otherwise reports the figure as unavailable with the reason stated, because counting eligible commitments is FIN-06's work (rule 4.8). FIN-05 therefore does not multiply a commitment's stored amount by occurrence counts: that semantics belongs to FIN-06 and its tests. Until FIN-06 lands, a period with commitments shows unallocated as unavailable rather than a number that might be wrong.
- **Completion is explicit.** `markCompleted` freezes the budget; FIN-10 will pass its review snapshot identifier in. A completed budget refuses allocation edits, and a period whose monthly account is completed refuses them too.
- **Deleting a category that a plan references is refused.** `FinancialCategoryUsage.current` now counts budget lines, which is the extension FIN-04 left for this issue.

## Archive

Format 4 adds `budgets` and `budgetAllocations` as optional arrays. Integrity rejects an allocation pointing at an absent budget or category, a budget pointing at an absent snapshot, an unknown status, and two budgets sharing one period. A format 1, 2 or 3 file carries no opinion about budgets, so a Replace leaves the device's plan in place, exactly as earlier formats treat their own newer records. Merge matches a budget by its period, so re-merging a backup cannot double a period's plan.

## Tests

`Tests/AccountTests/BudgetTests.swift` covers #80's six acceptance criteria plus validation, category usage, budget deletion and the V3 to V4 migration. `Tests/AccountTests/BudgetArchiveTests.swift` covers export, integrity rejection, replace, merge and the older-backup path. All are automated passes, awaiting owner acceptance; nothing here is device-verified.

## Known gap until FIN-06

A period that contains eligible commitments reports unallocated as unavailable, because the committed figure is not integrated yet. The no-commitment case shows the full figure. FIN-06 fills the seam; contract C1's worked example E1 (with its R11,500 of committed obligations) is then reproduced in full.
