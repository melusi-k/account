# FIN-02 — Financial domain model and calculation contracts

**Status:** approved by the owner on 9 December 2026 (`phonemsg-01M9DNYGFYZD6TPPVTMW4EXD0H`, 17:14: "Yes for both"), in the same answer that approved closing #13. That approval covers this document as written, including the section 5.3 call that financial categories are a separate record from the Phase 1 commitment categories. Implements issue [#77](https://github.com/melusi-k/account/issues/77) under the Stage 6 epic [#75](https://github.com/melusi-k/account/issues/75), following the owner's approval of PRD-002 on 9 December 2026 (`phonemsg-01M9CSEJAJZ1ZB1R72N1K6N7Y2`). The schema below landed as `AccountSchemaV2` with FIN-04 (#79), and every contract in section 8 lands as named automated tests in the same or the owning capability PR.

**Basis:** PRD-002 (product rules §4, language rules §5, calculation examples §7, decision register §11). Where this document and PRD-002 appear to disagree, PRD-002 wins and this document is corrected.

---

## 1. Purpose and scope

One shared financial domain, independent of any screen, that every Stage 6 capability (FIN-03 through FIN-19) builds on. In scope for this document: records, relationships, invariants, money and currency representation, value definitions, calculation contracts with worked examples and edge cases, and the persistence, migration, deletion, audit and historical-snapshot rules. Out of scope: user-interface structure (owned by each capability issue), financial-category defaults and validation (FIN-04), bank connectivity (FIN-16) and CSV interchange (FIN-17).

## 2. Money and currency representation

1. **Canonical form.** Every monetary value is a `DecimalAmount`: exact decimal text in the existing canonical grammar (`-?digits[.digits]`, no exponent, trailing fraction zeros stripped) paired with an explicit ISO 4217 currency code from the `CurrencyPrecision` table. No monetary value is ever held in a binary floating-point type, at any layer: storage, arithmetic, formatting input, export.
2. **Explicit currency on every record.** There is no default currency at the storage layer. A monetary record without a currency code is invalid and rejected at validation, as under AC-009.
3. **Arithmetic.** Calculations use `Decimal` over the canonical text. Sums are per-currency first; a mixed-currency total exists only as a conversion (rule 4 below) and never silently.
4. **Conversion and rounding.** A converted amount is computed as original amount times the recorded rate, rounded half-up to the target currency's minor unit, exactly once, at conversion time. Totals sum converted line values; they are not re-rounded. Rate, provider, target currency and provider timestamp are stored with every conversion snapshot (PRD-001 decisions 19, 20, 23). A cached rate older than 24 hours is not applied: the amount is excluded, and the total is labelled partial with included/excluded counts.
5. **Precision on entry.** Entered amounts keep the user's precision up to the currency's minor unit; extra fraction digits are rejected, never silently truncated (existing `CurrencyPrecision.validate` contract, AC-009). Blank stays absent; an explicit `0` stays an explicit zero.

## 3. Periods and dates

1. Every Stage 6 record with a date belongs to exactly one accounting period, resolved through the existing accounting-calendar engine under the user's configured accounting day (PRD-001 decisions 2 and 15; PRD-002 rule 4.1, FIN-D01).
2. Dates are stored as ISO 8601 calendar dates and manipulated as `CivilDate`: proleptic-Gregorian, no time zone, no DST. No Stage 6 rule may derive a period from a timestamp's wall-clock reading.
3. A change of accounting day takes effect from the next period; completed periods are never recalculated (rule 4.1).

## 4. Existing Phase 1 model (unchanged)

`AccountSchemaV1` carries eight records: `CategoryRecord`, `CommitmentRecord`, `CommitmentPauseIntervalRecord`, `WorkingAccountRecord`, `WorkingAccountEntryRecord`, `CompletedAccountSnapshotRecord`, `CompletedAccountEntrySnapshotRecord`, `AmendmentEventRecord`. Stage 6 does not change any of their fields, meanings or lifecycle rules.

Commitments enter Stage 6 calculations only through the existing eligibility engine (recurrence, activation and first due dates, end dates, dated pause/resume history), exactly as the monthly account consumes them (PRD-002 rule 4.8). No Stage 6 record duplicates a commitment's name, schedule or amount; links are by identifier only. The pause/resume quick actions delivered for AC-052 change nothing here: they write the same Phase 1 pause records the eligibility engine already reads.

## 5. Stage 6 records (schema V2)

All new records carry `id` (UUID, unique) and `createdAt`. All monetary fields are the pair `amountCanonical` + `currencyCode`, matching the Phase 1 storage convention. Derived values are named as such and are never persisted.

### 5.1 `IncomeSourceRecord`

A named place income is expected from (FIN-03). Fields: `name`, `expectedAmountCanonical` + `expectedCurrencyCode` (optional: a source may be irregular), `frequencyRawValue` (`weekly`, `fortnightly`, `monthly`, `yearly`, `irregular`), `nextExpectedDateISO` (optional), `isEnded`, `endedDateISO`. Invariants: a source with a frequency other than `irregular` carries an expected amount; ending a source never deletes its events or receipts.

### 5.2 `ExpectedIncomeEventRecord`

One expected receipt (rule 4.2, FIN-D02). Fields: `sourceID` (optional for once-off events), `expectedDateISO`, `periodStartISO` + `periodEndISO` (denormalised at write time from the accounting calendar; see invariant), `expectedAmountCanonical` + `currencyCode`, `note`. Receipts are `TransactionRecord`s linked by `linkedExpectedEventID`. Invariants: the denormalised period always equals the calendar's period for `expectedDateISO`; it is written once and changes only if the event is redated, which re-derives it. **Derived, never stored:** the event's state (`expected`, `partiallyReceived`, `received`, `missed`, `overReceived`), computed from the linked receipts' sum versus the expected amount and the period's end. Storing it would drift.

### 5.3 `FinancialCategoryRecord`

The classification for budgets and transactions (FIN-04 owns defaults and validation). Fields: `name`, `kindRawValue` (`expense`, `income`, `savings`), `isArchived`, `sortOrder`. Invariants: archiving never deletes; a category referenced by a completed budget or any transaction cannot be deleted, only archived. **Design call, flagged:** financial categories are a separate record from the Phase 1 `CategoryRecord`. Commitment categories carry AC-011 rename/delete rules that protect commitment history; budget categories need their own lifecycle (archive without touching completed budgets), and merging the two would couple two histories with different freezing rules. FIN-04 confirms the default set.

**Implemented (FIN-04, #79).** `FinancialCategoryRecord` is in `AccountSchemaV2`, added by a lightweight migration, with the fields above plus three the implementation needed: `expenseNatureRawValue` (`fixed` or `variable`, expense categories only, so the default set can separate fixed obligations from variable spending without a fourth kind), `canonicalKey` (set on the seeded defaults only, so a default stays recognisable after a rename, across a restore and on another device) and `updatedAt`. Defaults are ordinary records: they can be renamed, reordered, archived and restored; a default is never deleted (archiving is how it leaves the picker, which also stops it being seeded again), and a category a transaction or a budget line depends on is archived rather than deleted.

### 5.4 `BudgetRecord`

One budget per accounting period (rule 4.3, FIN-D01). Fields: `periodStartISO`, `periodEndISO`, `statusRawValue` (`open`, `completed`), `completedAt`, `completedSnapshotID` (optional, links 5.10). Invariants: at most one budget per period (the period pair is unique); a completed budget and its allocations are immutable; corrections go through the amendment flow only (rule 4.10, FIN-D08).

### 5.5 `BudgetAllocationRecord`

One planned amount for one category in one budget. Fields: `budgetID`, `categoryID`, `amountCanonical` + `currencyCode`. Invariants: unique `(budgetID, categoryID)`; an allocation is an intention: it creates no transaction and moves no money; a category with no allocation is unplanned, which is not a zero (rule 4.4).

### 5.6 `FinancialAccountRecord`

A manually defined cash or bank account (rule 4.6, FIN-D05; FIN-19). Fields: `name`, `kindRawValue` (`cash`, `bank`), `currencyCode`, `openingBalanceCanonical` (optional; absent means no opening balance recorded, displayed as unavailable, never as zero), `openingBalanceDateISO` (optional), `isArchived`. Invariants: one currency per account; shown balances are always calculated (section 7) and labelled as such.

### 5.7 `TransactionRecord`

One actual financial movement (rules 4.6, 4.7; FIN-07, FIN-08). Fields: `kindRawValue` (`income`, `expense`, `refund`, `transfer`), `amountCanonical` + `currencyCode` (always the original amount, rule 4.9), `dateISO`, `periodStartISO` + `periodEndISO` (denormalised as in 5.2), `accountID`, `categoryID` (required for `expense` and `refund`; absent otherwise), `linkedExpectedEventID` (optional, income only), `linkedCommitmentID` (optional: a payment toward an obligation), `linkedSavingsGoalID` (optional), `linkedTransactionID` (optional: the transfer counterpart or the refunded expense), `conversionEvidenceJSON` (optional: rate, provider, timestamp, target currency, for multi-currency transfers), `note`. Invariants:

- Amounts are positive; direction comes from `kindRawValue` and, for transfers, from the pair (rule 6.1).
- A transfer is exactly two records, one debit and one credit, linked by `linkedTransactionID`; each side keeps its own currency and, when they differ, its conversion evidence. A transfer has no category and counts as neither income nor expense.
- A refund links the expense it offsets; it is never income.
- `linkedCommitmentID` records payment state only; it never changes the commitment's monthly-account answer (FIN-D07).
- A transaction dated in a completed period cannot be created, edited or deleted outside the amendment flow (rule 4.10, FIN-D08).
- Possible duplicates are flagged for the user to confirm or keep; nothing is silently merged or discarded (rule 4.7).

### 5.8 `SavingsGoalRecord`

An optional intended saving target (FIN-11). Fields: `name`, `targetAmountCanonical` + `currencyCode` (optional: an open-ended goal is allowed and shown without a percentage), `targetDateISO` (optional), `isArchived`. Contributions are `TransactionRecord`s (expense kind, savings category, `linkedSavingsGoalID` set): a contribution is actual spending out of an account, never double-counted as a separate deduction.

### 5.9 `RolloverEventRecord`

FIN-12 (rule 4.5, FIN-D04), schema version 9. Fields: `categoryID`, `fromPeriodStartISO`, `toPeriodStartISO`, `amountCanonical` + `currencyCode` (signed: positive or negative balances both carry), `createdAt`. The default reset behaviour creates no records here. A carried balance is always a visible event with its source period; it never rewrites a completed budget. A carried balance is the period's opening balance: the budget, the plan-versus-record and every review built on it read it beside the allocation, so the closing balance is the opening balance plus the allocation less what the register recorded, and no screen has a second version of that arithmetic. Nothing writes an event when a period is completed: the person confirms the carries at the start of the period they land in. Confirming twice writes nothing more, and a category is never carried twice for the same pair of periods. A confirmed carry is removable while the period it carried into is open, and frozen once that period is completed: an open period is not history yet. When the source period's figures move after a carry is confirmed, the screen states the difference and offers to carry the new figure; the stored event is never rewritten on its own.

### 5.9a `RolloverRuleRecord`

FIN-12 (rule 4.5, FIN-D04), schema version 10. Fields: `categoryID` (one rule per category), `ruleRawValue` (`reset` or `carry`), `updatedAt`. A category with no record is on the default, reset, so choosing reset writes nothing that matters and an empty table means nothing carries. The rule lives in the store and in the archive, not in a setting, so a restore cannot turn a carrying category back into a resetting one. A stored value this build does not know is reported as unknown, never read as reset.

### 5.10 `CompletedFinancialReviewSnapshotRecord` and entry records

The immutable result of completing a period's financial review (rule 4.10; FIN-10). Fields on the snapshot: `periodStartISO`, `periodEndISO`, `version`, `parentSnapshotID` (optional, the amended-from version), `completedAt`, plus frozen JSON payloads: the budget and its allocations, the expected income events with their receipt sums, the transaction totals per category and kind, the committed-obligation totals, and every conversion snapshot applied. Invariants: versions form a chain through `parentSnapshotID`, exactly as completed monthly accounts do; a snapshot is never edited; re-completion after an amendment writes a new version; every figure in the payload is reproducible from the frozen inputs (section 8 contracts).

## 6. Relationships and invariants

```
AccountingCalendarEngine (existing)
        |  resolves every dated record to exactly one period
        v
IncomeSourceRecord 1---* ExpectedIncomeEventRecord 1---* TransactionRecord (income)
FinancialAccountRecord 1---* TransactionRecord
TransactionRecord (transfer) 2 linked sides, same linkedTransactionID pair
TransactionRecord (refund) *---1 TransactionRecord (expense)
TransactionRecord *---0..1 CommitmentRecord (payment link, by id only)
TransactionRecord *---0..1 SavingsGoalRecord
BudgetRecord 1 per period 1---* BudgetAllocationRecord *---1 FinancialCategoryRecord
BudgetRecord 0..1---1 CompletedFinancialReviewSnapshotRecord (per version chain)
CommitmentRecord (existing) --- eligibility engine --- committed obligations (computed)
```

- **6.1 Transfer pairing.** Both sides are written in one transaction; a half-written transfer is impossible. Deleting one side deletes the pair (both are in open periods) or is refused (either side in a completed period: amendment only).
- **6.2 Referential discipline.** Links are UUIDs resolved at read time, as in Phase 1. A missing linked record renders factually ("Deleted account", mirroring "Deleted category"), never a crash and never a silent drop from totals: totals that depended on it are labelled with what is missing.
- **6.3 Single counting.** Every query that produces a total excludes `transfer` from income and expense sums, counts refunds against their expense's category, and counts each linked pair once (rule 4.7).

## 7. Value definitions

These are the only definitions of these words anywhere in Stage 6 (PRD-002 glossary carries the user-facing wording).

- **Planned:** any intention figure: expected income, committed obligations, allocations.
- **Expected income:** sum of `ExpectedIncomeEventRecord.expectedAmount` for the period, per currency.
- **Committed obligations:** sum over eligible commitments of their scheduled amounts in the period under the Phase 1 eligibility rules, weekly and fortnightly counting actual occurrences (contract C3). Computed, never stored.
- **Allocated:** sum of `BudgetAllocationRecord.amount` for the period's budget, per currency.
- **Actual:** sum of `TransactionRecord` amounts by kind and category, transfers excluded, refunds offsetting expenses.
- **Outstanding:** for a commitment-linked obligation, scheduled amount minus linked payments; the remainder stays outstanding until fully paid (contract C6).
- **Unallocated:** expected income − committed obligations − total allocations, per currency (rule 4.4). **Unavailable, with the reason stated, when no expected income is recorded; never displayed as zero** (FIN-D03).
- **Calculated balance:** opening balance (when recorded) plus signed transaction sums for the account, income and received transfers positive, expenses, refunds-netted and sent transfers negative. Always labelled "calculated from recorded activity" (FIN-D05). Without an opening balance it is a sum of recorded activity, labelled as such.

## 8. Calculation contracts

Each contract is a named, testable rule. Implementation PRs reproduce the worked example exactly and cover the listed edge cases. PRD-002 §7 examples E1–E9 are binding and reproduced here by number.

- **C1. Unallocated amount.** Rule 7 (unallocated). Worked example E1: 32,000 − 11,500 − 9,000 = **R11,500**. Edge cases: negative result shown as a shortfall in neutral words (language rule 6); allocations exceeding income is a fact, not an error.
- **C2. Unavailable unallocated.** No expected income recorded: the value is unavailable with the reason stated; never zero, never a negative guess. Worked example E2. Edge cases: income recorded but fully outside the period; an event expected but with no amount (irregular source).
- **C3. Occurrence-counted commitments.** Weekly and fortnightly obligations count actual scheduled occurrences in the period, pauses included. Worked example E3 (5 Fridays = R1,000, 4 Fridays = R800). Edge cases: a paused occurrence (AC-014 inclusivity), a commitment ending mid-period (AC-016), month-end anchors (AC-013).
- **C4. Budget versus actual.** Per category: remaining = allocation − actual; stated as "above plan"/"below plan", never a verdict. Worked example E4. Edge cases: a category with actuals and no allocation (unplanned spending, shown factually); refunds netting a category negative for the period.
- **C5. Credit card counted once.** The purchase is the expense against the card account; the repayment is a transfer. Worked example E5. Edge cases: repayment in a later period than the purchase (each period counts its own records; no double count across periods); partial repayment.
- **C6. Partial commitment payment.** Outstanding = scheduled − paid; planned capacity unaffected. Worked example E6. Edge cases: overpayment shown factually as more than scheduled; payment unlinked then relinked; a payment dated in a different period than the obligation's (each period shows its own facts; the link, not the date, settles outstanding).
- **C7. Multi-currency totals.** Convert at the snapshotted rate, round half-up to the target minor unit once, store the evidence; stale rates exclude and label partial. Worked example E7. Edge cases: zero-minor-unit targets (JPY: no fraction after rounding); three-digit minor units (BHD); all rates stale (total unavailable, not zero); rate timestamp exactly 24 hours old (accepted; older than 24 hours is the boundary).
- **C8. Rollover (reserved for FIN-12).** Closing balance carries as a recorded event; default reset carries nothing. Worked example E8, both signs.
- **C9. Cross-currency transfer.** Both sides preserved with the rate evidence; income and expense totals unaffected. Worked example E9. Edge cases: same-currency transfer (no evidence needed); transfer between an account and itself rejected; missing rate: the transfer records both original amounts and marks the conversion unavailable rather than inventing a rate.
- **C10. Reproducibility.** Every figure on a completed review snapshot is recomputed from the snapshot's frozen inputs and matches. Edge cases: re-completion after amendment produces a new version that also reproduces; a snapshot read after a later accounting-day change still reproduces from its frozen period.

## 9. Persistence, migration, deletion, audit and history

1. **Migration.** `AccountSchemaV2` appends the records of section 5 to the V1 set; no V1 record changes shape, so the migration is a lightweight, additive stage. Rollback strategy: no destructive or renaming stage is introduced; a failed open follows the existing recovery screen (nothing deleted, retry offered). Migration and rollback are proven by automated tests in the schema PR (#77's criterion).
2. **Deletion.** Deletion is always explicit and never silent, mirroring Phase 1. An account or category referenced by any transaction or completed budget cannot be deleted, only archived. A savings goal with contributions cannot be deleted, only archived. Transactions in open periods delete individually; in completed periods, the amendment flow only. Transfer sides delete as a pair (rule 6.1).
3. **Audit.** Every record carries `createdAt`; completed financial reviews are immutable version chains with field-level amendment evidence carried by the existing amendment flow (rule 4.10, FIN-D08). No Stage 6 record overwrites a prior state in place except open-period budgets, allocations, transactions and rollover events carrying into an open period, whose edits are the user's current intent.
4. **History.** Completed periods (budgets, income events, transaction totals, applied conversion snapshots) are frozen into the review snapshot at completion and never recalculated, so historical results are reproducible indefinitely (contract C10). Expected and received values remain intact per event (rule 4.2).
5. **Backup and restore.** The V2 records join the existing archive format in the same merge/replace semantics (AC-032–AC-037); that work is mapped in the first implementation PR's evidence, not assumed. **Landed with FIN-04:** archive format 2 carries `financialCategories`; a format 1 file stays readable, and a format 1 backup restored with Replace leaves financial categories in place because that backup had no opinion about them. Evidence: `FinancialCategoryArchiveTests` (export, replace, merge, payload validation, format 1 restore).

## 10. Compatibility boundaries

- Phase 1 records, behaviours and tests are untouched: existing commitment, accounting, history, reminder, backup and Apple-surface journeys stay regression-green (#77's criterion).
- Stage 4 #19 keeps its scope (insight totals, trends, conversion behaviour, app lock); this model stores no insight figures, and Stage 6 totals reuse the same conversion service rather than adding a second one (PRD-002 §9).
- Payment state never merges into kept/not kept/partly kept answers (FIN-D07), and no Stage 6 figure appears in widgets, Watch or Live Activities without its own owner decision (FIN-D09).

## 11. Acceptance-criteria mapping (issue #77)

| #77 criterion | Where it is met |
| --- | --- |
| Approved schema and relationship diagram | Sections 5 and 6, on owner approval of this document |
| Calculation contracts include worked examples and edge cases | Section 8, C1–C10 |
| Decimal-safe arithmetic; no binary floating-point money | Section 2, rules 1 and 3; enforced in code review per PR |
| Explicit currency on every monetary record | Section 2, rule 2; section 5 field lists |
| Historical period results are reproducible | Sections 5.10 and 9.4; contract C10 |
| Migration and rollback strategy is tested | Section 9.1; schema PR tests |
| Existing Phase 1 records and behaviour remain compatible | Sections 4 and 10 |

## 12. Open decisions carried

- **FIN-D13 (currency wiring)** is closed: the owner chose "wire it now" on 9 December 2026 (`phonemsg-01M9D5YT46C214E9347V7JBM58`). Conversion is wired into account completion (PR #103, `d54ea64`): the snapshot freezes the summary and per-line evidence, so section 8 C7 builds on that path. No narrowing is needed.
- **Financial categories (FIN-04, #79)** — resolved. Section 5.3's separation call stands, owner-approved on 9 December 2026 (`phonemsg-01M9DNYGFYZD6TPPVTMW4EXD0H`). The default set ships income, fixed obligations, variable spending and savings. Issue #79's "transfers" default is met by the record rule rather than by a category: a transfer carries no category (section 5.4), so every kind rejects the transfer use and a transfer default would be a category nothing may use.
- FIN-15 and FIN-16 each need explicit owner approval before any build (FIN-D12); their records are deliberately absent from this schema.
