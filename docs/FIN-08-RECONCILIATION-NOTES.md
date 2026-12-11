# FIN-08 — reconciliation: implementation notes

Implementation of issue [#83](https://github.com/melusi-k/account/issues/83), the layer that compares what the period scheduled with what the register recorded. It reads FIN-07's transactions, FIN-19's accounts and FIN-06's capacity, and adds no records of its own. Governed by FIN-02 section 7 ("Outstanding"), contract C6 (outstanding = scheduled − paid, planned capacity unaffected), contract C5 (credit-card treatment) and PRD-002 rule 4.7 (one payment, one effect).

## What it adds

- `CommitmentReconciliation`, one per commitment with an occurrence in the period: what the period scheduled, the payments counted against it oldest first, what those payments settle, what is outstanding, any overpayment, the obligation state, and the payments that could not be counted with the reason for each.
- `CommitmentPayments`, the one reader of "what is paid": the period's expenses that name a commitment, each net of the refunds that name it. FIN-06's capacity count reads through the same definition, so the state an obligation reports and the outstanding figure cannot disagree.
- `CommitmentReconciliationEngine.reconciliations(period:today:in:)` for the period, and `reconciliation(commitmentID:period:today:in:)` for one commitment.
- Nothing is written and no figure is stored: every one is computed from the records that are there.

## Decisions

- **The link settles the obligation, not the date.** A payment settles the commitment it names whatever day of the period it carries, and a refund reduces the payment it names whatever period the refund itself falls in. The link decides in both cases, which is contract C6.
- **Paid is measured against the period's scheduled total.** This is the one change to FIN-06's behaviour: the state is decided against the occurrences the period contains, so one week of a weekly commitment no longer reads as the whole period paid. `CommitmentCapacity` now accepts the payments map the reconciliation has already read rather than reading the store twice; its existing `obligations(period:today:in:)` signature is unchanged and still reads for itself.
- **Outstanding never goes below zero, and overpayment is stated separately.** Money paid beyond what was scheduled is a fact the user should see, not an error and not a negative outstanding.
- **A payment in another currency is reported, never converted.** No rate is invented for money the user recorded by hand (FIN-02 section 2.4, contract C7). The payment is listed as unreconciled with that reason, so it is neither converted nor dropped.
- **A commitment with no amount has nothing to reconcile against.** Its payments are listed as unreconciled with that reason, and outstanding is unavailable rather than zero, which is rule 4.4's discipline.
- **Refunds put back only what they name.** A refund that names an expense which is not a payment toward a commitment changes no obligation, and a refund of a payment dated in a later period still reduces it.
- **Credit cards (contract C5).** The purchase is the expense and is counted once, held against the card account. The repayment is a transfer between the user's own accounts, so it is neither income nor expenditure, and a repayment in a later period does not count the purchase again. The balances follow from the records: bought 1,200 and repaid 1,200 leaves the card at zero and the bank at −1,200.
- **A transfer is two legs and neither is spending.** One recorded transfer is two records, both excluded from income and expenditure, and neither becomes a payment toward a commitment.
- **A possible duplicate is flagged, never merged or discarded.** The warning writes nothing; the user's confirmation keeps both records, and the reconciliation counts what the user kept and states the overpayment that follows.

## Effect on the plan

Planned capacity is unchanged. A payment is spending and is never a second deduction from the obligations the plan already counts, which is rule 4.8. What is new is the comparison: outstanding is scheduled less paid, per commitment and per period, with both sides in the commitment's own currency.

## Archive

No new records and no format change. FIN-08 adds no schema version, because every figure is derived from `TransactionRecord`, `FinancialAccountRecord` and the commitments that already exist. Nothing here needs a migration.

## Tests

`Tests/AccountTests/CommitmentReconciliationTests.swift` maps the seven acceptance criteria:

- One payment creates one actual financial impact: `aPaymentCountsOnceAsSpendingAndNeverAsCapacity`.
- Partial payments reduce the outstanding obligation by the correct amount: `aPartialPaymentReducesOutstandingByWhatWasPaid`, `aWeeklyCommitmentIsMeasuredAgainstThePeriodsTotal`, `anOverpaymentIsStatedAsMoreThanWasScheduled`, `theLinkSettlesTheObligationAndNotTheDayOfThePayment`.
- Refunds offset the appropriate actual expense: `aRefundPutsBackWhatThePaymentSettled`, `aRefundDatedInALaterPeriodStillReducesThePaymentItNames`, `aRefundOfAnUnlinkedExpenseLeavesTheObligationAlone`.
- Internal transfers do not inflate income or expenditure: `anInternalTransferLeavesIncomeAndExpenditureAlone`.
- Credit-card purchase and repayment treatment is consistent and documented: `aCardPurchaseAndItsRepaymentCountThePurchaseOnce`, `aRepaymentInALaterPeriodDoesNotCountAgain`, and the contract C5 rule above.
- Duplicate warnings preserve user control: `aPossibleDuplicateIsFlaggedAndKeptWhenTheUserConfirmsIt`.
- Reconciliation tests cover same- and multi-currency cases: `aPaymentInAnotherCurrencyIsReportedAndNeverConverted`, `aMultiCurrencyTransferTouchesNoCommitment`, `aCommitmentWithNoAmountReportsItsPaymentsAsUnreconciled`.

All of it is automated passes, merged in #125 as `8d4d4f4` on 11 December 2026, awaiting owner acceptance. Nothing is device-verified.
