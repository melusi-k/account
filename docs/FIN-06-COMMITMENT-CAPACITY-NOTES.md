# FIN-06 — commitments in budget capacity: implementation notes

Implementation of issue [#81](https://github.com/melusi-k/account/issues/81), filling the seam FIN-05 left in `BudgetManagement.committedObligations`. Governed by FIN-02 section 7 (committed obligations), contract C3 (occurrence-counted commitments) and PRD-002 rule 4.8 (commitments consume capacity automatically, and are never re-entered as budget lines).

## What it adds

- `CommitmentCapacity` counts the period's obligations from the commitments that already exist. No commitment record is copied, no allocation is created, and nothing is written: the whole file reads.
- `CommitmentObligation` carries the commitment, its occurrence count in the period, its amount for one occurrence, what is recorded against it in the period, and a state.
- `BudgetManagement.committedObligations` now delegates to it, so the plan's unallocated figure includes commitments with no change to any caller.

## Decisions

- **Eligibility is not re-implemented.** Occurrences come from `MonthlyAccountStore.eligibleSet`, which is the Phase 1 engine the monthly account itself uses. Recurrence, first due dates, activation dates, effective end dates and dated pause history therefore behave exactly as they already did, and the count cannot drift from the account's own view. No Phase 1 code is modified, so its tests stay as they were.
- **The amount is per occurrence.** A weekly commitment of R200 with five Fridays in the period is R1,000 and with four is R800, which is PRD-002 example E3. The obligation shows both numbers rather than only the total.
- **States name what happened to the money.** `notYetDue`, `due` (due and unpaid), `partiallyPaid`, `paid`. "Due" is a date fact against a supplied today; nothing is graded.
- **A payment is spending, not capacity.** A linked expense inside the period is read to say what is paid, and is never subtracted from the obligation. The obligation is counted once in planned capacity and the payment counts once as actual spending, which is rule 4.8 and issue #81's "never deducts the obligation twice". FIN-07 owns the register that writes those transactions and FIN-08 owns reconciliation; this file only reads the link.
- **A commitment with no amount makes the total unavailable.** The obligation still appears, with no amount, and the committed total is reported as unavailable with the commitments named. A smaller total would be a wrong number presented as a right one.

## Effect on the plan

With FIN-06 in place, `BudgetManagement.summary` produces contract C1's figure whenever every due commitment carries an amount: expected income minus committed obligations minus allocations. E1's shape (32,000 expected, 9,500 committed, 4,000 allocated, 18,500 unallocated) is asserted in the tests. The unavailable states remain for the cases contract C2 describes.

## Archive

No new records and no format change: commitments, budgets and allocations were already in formats 3 and 4. Nothing in this issue needs a migration.

## Tests

`Tests/AccountTests/CommitmentCapacityTests.swift` maps the six acceptance criteria: obligations appear without re-entry; weekly and fortnightly occurrences count (E3's 5 and 4 Fridays); a pause removes only the occurrences it covers, an ended commitment stops at its end date, and a commitment due in a later period does not count yet, including the not-yet-due state; an unpaid obligation uses capacity without becoming spending; a linked payment leaves the capacity and the unallocated figure alone while marking the obligation paid, with a partial payment stated as partly paid; and the count matches the existing eligibility engine with the monthly account still offered. `BudgetTests` was updated where it asserted the FIN-05 seam: the committed figure now appears automatically, and the no-amount case keeps unallocated unavailable.

All of it is automated passes, awaiting owner acceptance. Nothing is device-verified.
