# FIN-07 — review fixes: refund integrity, period navigation, amendments, recovery

The review on PR #117 raised four blocking findings. This note records each one against the code that
was in the pull request, what changed, and what now proves it. Nothing was weakened and no assertion was
dropped: every test that existed before still asserts what it asserted.

## 1. Refund integrity

**Finding.** Several refunds could together exceed the expense they offset, and an expense with refunds
could be edited so its amount, currency or category no longer matched what the refunds point at.

**Against the code.** `TransactionManagement.validate` checked that a refund's target is an expense and
that category and currency match, and never summed the refunds already pointing at that expense.
`update` validated the edited draft against itself and never against those refunds. Deleting an expense
with refunds was guarded; editing one was not.

**Fix.**
- `refundedTotal(of:excluding:in:)` sums the refunds that point at an expense.
- Creating or editing a refund now requires `already refunded + this refund <= the expense's amount`.
  Equality is allowed: refunding the whole expense is a real thing. New error
  `refundExceedsTheExpense(remainingCanonical:currencyCode:)`, which carries what is left so the message
  can say it.
- Editing an expense that has refunds now freezes the three fields those refunds must match (amount,
  currency, category) with `expenseIsFixedByItsRefunds`. Its description, note and date stay editable,
  and deleting the refunds frees it again. The same freeze holds on the amendment path.
- The refund being edited is excluded from its own total, so a refund can be corrected downward.

**Deliberate, not incidental: the amount is frozen with them.** All three fields a refund must match
are frozen while a refund points at the expense. Currency and category are exact matches the refund's
own validation requires, so a change there would leave a refund pointing at an expense it no longer
agrees with. The amount is frozen by decision as well. A refund is a portion of the expense it names,
and the register cannot recompute that portion, so moving the expense's amount would leave every refund
describing a payment that no longer matches what it was taken from. Letting the amount rise, which
would keep the arithmetic valid, was considered and rejected: it would make one rule allow or refuse
the same edit depending on its direction, and the user has an honest way out instead, which is to
remove the refunds and record them again against the corrected expense. This is recorded here so a
reviewer reads a decision rather than an accident.

**Tests** in `TransactionTests`: `refundsMayNotAddUpToMoreThanTheExpense`,
`refundsThatAddUpToExactlyTheExpenseAreAllowed`, `aRefundEditCannotPushTheTotalPastTheExpense`,
`anExpenseWithRefundsCannotChangeItsAmountCurrencyOrCategory`,
`anExpenseWithRefundsKeepsItsWordsEditable`, `anExpenseCanBeEditedAgainOnceItsRefundsAreGone`.

## 2. Period navigation

**Finding.** The register derived its period from today, so history could not be browsed, although the
issue's scope asks for filtering by period.

**Against the code.** `TransactionManagement.transactions(in: period:)` already read any period; the view
pinned the period to today and offered no way to step.

**Fix.**
- `AccountingCalendarEngine.previousPeriod(before:accountingDay:)`, symmetric to the existing
  `nextPeriod`. It walks back by taking the day before a period's first day, which belongs to the period
  before it by definition, so it works for any accounting-day anchor without new month arithmetic.
- `TransactionsView` anchors to a date the user can step: Previous, Next and Today, the period's dates in
  the summary, and a completed period marked as history. Next stops at the current period.

**Tests** in `PeriodNavigationTests`: the previous period ends the day before the current one starts,
stepping back and forward returns to the same period, an anchor on the 25th steps back to its own
boundary, a nonsense accounting day is refused, and twelve steps back reach last January. In
`TransactionTests`: `theRegisterReadsAPeriodThatIsNotTheCurrentOne` and
`aCompletedPeriodStaysReadableAfterItCloses`.

## 3. Completed-period amendments

**Finding.** Create, edit and delete in a completed period were refused, but there was no amendment or
audit path, so AC-5 ("completed-period corrections follow explicit amendment/audit rules") was met by
refusal alone.

**Design.**
- New record `TransactionAmendmentRecord`: the movement's id, the period the correction belongs to, the
  kind (created, edited, deleted), a required reason, when it happened, the movement as it was
  (`beforeJSON`), as it stands (`afterJSON`) and the names of the fields that changed. It joins
  `AccountSchemaV5`, which this stage already introduces, rather than opening a version of its own.
- The Phase 1 `AmendmentEventRecord` is not reused: it is bound to a monthly-account snapshot (period
  lineage, from and to snapshot ids, working account) and the register has no snapshot to bind to.
- **Who may correct a closed period:** the user, in the register. This app has one actor and no second
  account, so there is no separate permission to check. What is checked is that the period is completed,
  that a reason was given, and that the correction passes exactly the rules an open-period write passes.
- **What is written:** the movement's change and one audit row, in one store transaction, with everything
  that can throw computed and encoded before the first mutation (a throw inside `context.transaction`
  does not roll back on this platform, which this codebase already relies on elsewhere).
- `TransactionAmendmentManagement.amend` keeps the movement's id, so a refund, an expectation or a
  commitment that points at it keeps pointing at it. `record` adds a forgotten movement to a closed
  period. `remove` takes one out and keeps what it was in the audit. An expense that refunds point at
  is still refused removal. The amendment path covers the movement kinds FIN-07 records; a transfer is
  not one of them, because the register refuses the kind outright until the accounts that make a pair
  possible arrive.
- **The consequence, stated rather than implied:** the register has no completed snapshot, so an
  amendment changes what the closed period's derived actuals report. The audit row is the record of why.
  That is a product-visible behaviour and it is the trade the register makes instead of freezing a
  snapshot it does not have.
- The UI puts this in reach: in a completed period the add button offers "Record a movement in this
  period", a row's action becomes "Correct", and the sheet asks for the reason before anything is
  written. The period's Amendments section lists every correction with its reason and time.
- The audit travels in archive format 6 (`ArchiveTransactionAmendment`), and a file whose audit points
  at a movement it does not contain is refused at validation, unless the row records a removal, which is
  the one kind that legitimately outlives its movement.

**Tests** in `TransactionAmendmentTests`: a correction changes the movement and writes the audit (with
the changed fields and the before/after values), a correction without a reason is refused, an open period
is edited directly rather than amended, plain writes in a completed period are still refused, a forgotten
movement can be added, a movement can be removed with the audit keeping what it was, a correction changes
what the closed period reports, a correction cannot move an expense out from under its refunds, a
correction cannot over-refund, and the audit survives relaunch. In `TransactionArchiveTests`: the audit survives a restore, a row pointing at a missing
movement is refused unless it records a removal, and a row without a reason is refused.

## 4. Failure recovery and the existing-store upgrade

**Interrupted write.** `TransactionRecoveryTests.anInterruptedWriteLeavesNothingBehind` writes one
movement and saves it, then inserts a second one with autosave off, drops the container without saving,
and reopens through the app's own container and plan: the saved movement is there unchanged, the unsaved
one is not, the period's actuals count one expense, and a new movement then records cleanly on that store.
`aRefusedWriteLeavesNothingToRecover` does the same for the refusals: an over-refund and a movement with
no category are both refused before the first insert, so there is nothing on disk to repair. Together
they show a write that does not finish, or does not pass validation, leaves the store exactly as it was.
Both tests open every store through a helper that holds the container for the whole body and releases it
on return: a container created as a temporary is not kept alive by the context taken out of it, and a
context whose container has gone is a trap, not a recovery test.

**Existing store, V4 to V5.** `TransactionRecoveryTests.aStoreWrittenAtVersionFourOpensAtVersionFiveAndKeepsItsRows`
writes a store at `AccountSchemaV4` with no plan, reopens it through `AccountCurrentSchema` and
`AccountMigrationPlan`, and asserts the row survives with its fields, that version 4's record set cannot
hold the amendment record while version 5's can, and that a correction to that row's completed period is
written through the amendment path on the migrated store.

**What that proves, and what it does not.** The fixture is written with `AccountSchemaV4`'s own frozen
types, so it carries the version 4 schema the plan knows and the stage migrates it: this proves the staged
V4-to-V5 machinery. The store the published 0.2.594 build wrote is a different thing, and it is covered
separately. That build shipped version 3, not version 4, so its record set carries the version 3 shape of
`TransactionRecord`, without the description field. `ShippedStoreOpensTests` opens a store that build wrote
with its own definitions, committed as `Tests/Fixtures/v3-store` by the `v3 store fixture` workflow from
the tag itself, through the current plan from version 3 to version 6. Neither test is the other's evidence:
this one proves the staged machinery with a fixture this repository writes, and that one proves the
released store opens.
