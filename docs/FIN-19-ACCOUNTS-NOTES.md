# FIN-19 — financial accounts and transfers: implementation notes

Implementation of issue [#94](https://github.com/melusi-k/account/issues/94). Governed by FIN-02 sections 5.6, 5.7, 6.1 and 7 (the account record, the transaction record, transfer pairing and the calculated balance) and PRD-002 rule 4.6 (an account is the user's own, never a bank connection).

## What it adds

- `FinancialAccountModels.swift`: `FinancialAccountKind` (cash or bank), `TransferDirection` (debit or credit), `FinancialAccountRecord`, `FinancialAccountBalance`, `FinancialAccountError`, `FinancialAccountRules` and `FinancialAccountManagement` (read by id and by list, create, rename, set or clear the opening balance, archive, restore, delete, and the balance of one account or all of them).
- `TransactionDraft.accountID`: which account a movement moved money in or out of. Optional, so a movement recorded before any account exists still stands, and validated when it is there.
- `TransferDraft`, `TransferConversionEvidence` and `TransactionManagement.recordTransfer`: a transfer is written as a linked debit and credit in one store transaction, so a half-written transfer cannot exist.
- Nine new `TransactionError` cases for accounts and transfers, and one retired: `transfersNeedFinancialAccounts` is gone, because the thing it refused is now recorded.
- `AccountSchemaV6`: the plan's record set gains `FinancialAccountRecord` on top of version 5, with `migrateV5toV6` as a lightweight stage. Version 5 already exists on the merged code: it carries `TransactionAmendmentRecord`, the audit a correction to a completed period writes, which shipped with FIN-07's review fixes. `AccountCurrentSchema` now names V6.
- `AccountsView`, linked from Settings > Money beside Transactions. The account list shows each calculated balance labelled as calculated, keeps archived accounts in their own section, and offers add, edit, rename, archive, restore and delete.
- `TransactionsView`: an account picker on the movement form (offering only accounts in the movement's currency), an account filter on the list, both ends of a transfer shown on the row, and a separate Transfer form that records the pair.
- Archive format 7: `ArchiveFinancialAccount` and `ArchiveTransaction.transferDirectionRawValue`, with account references, directions and whole transfer pairs validated before a file is restored.

## Which of FIN-07's transfer refusals this turns on, and which stay

FIN-07 refused every transfer with `transfersNeedFinancialAccounts` and named FIN-19 as the stage that would lift it. That is the one refusal this stage turns on:

- **Turned on: a transfer is recorded.** `recordTransfer` writes both ends, one debit in the account the money left and one credit in the account it arrived in. A transfer is still not income and still not an expense, so a period's actuals count it (`transferCount`) and add nothing to income, expenses or any category.
- **Turned on: a movement can name the account it moved through**, and a balance can be calculated from what was recorded.
- **Turned on, in place of the old refusal: a single-sided transfer draft is refused** with `transferMustBeRecordedAsAPair`. The refusal did not disappear; it moved to the reason that actually protects the register. `TransactionManagement.create` and `update` still refuse `TransactionKind.transfer`, because one side of a pair is a movement with no counterpart.
- **Stays refused, unchanged: refunds.** A refund still names the expense it offsets, must match its category and currency, and the expense still cannot be deleted while the refund points at it.
- **Stays refused, unchanged: duplicate flagging.** A likely duplicate is still flagged and never merged, and confirming is still the caller's act.
- **Stays refused, unchanged: a completed period.** Creating, editing or deleting a movement dated inside a completed period is still refused with `completedPeriodRequiresAmendment`. A transfer is now covered on both ends: deleting one side requires both periods open, so a pair cannot be pulled apart across history.
- **Stays refused, unchanged: a category on a transfer.** A transfer carries no category, and one supplied is refused rather than dropped.

## Decisions

- **A version is added when the record set changes, and each record type gets its own.** FIN-19 adds `FinancialAccountRecord`, so the plan gains `AccountSchemaV6` with a lightweight stage from version 5. It does not share version 5 with the amendment audit: version 5 is already merged and on devices that ran FIN-07, and a version is a fixed record set, so the accounts take the next number instead of rewriting one that shipped. A field with a default migrates inside the current version, which is why the transfer direction rides V6 as a defaulted field rather than opening a version of its own; a new record type changes the schema checksum, so it needs the stage.
- **An account is the user's own record.** No bank connection, no imported statement and no fetched balance appears anywhere in the feature. The user types the account, its kind, its currency and, if they want one, its opening balance and the date that balance was true.
- **A balance is a calculation, and it is labelled as one.** `FinancialAccountBalance.calculated` is the opening balance plus income, minus expenses net of refunds, plus transfers received, minus transfers sent. The view says "calculated" rather than presenting the figure as a bank balance.
- **No opening balance is not zero.** An account with no opening balance and no recorded movements reports `hasNothingToShow`, and the view shows no figure instead of a zero that would be wrong. An opening balance and its date travel together: neither half is accepted alone.
- **A movement before the opening balance is left out, and counted as left out.** The opening balance already states the position on its date, so adding earlier movements would count them twice. `movementsBeforeOpeningBalance` says how many were left out rather than hiding them.
- **One currency per account.** That is what makes a balance a sum instead of a conversion. A movement in another currency is refused with `accountCurrencyMismatch`, and the form only offers accounts in the movement's own currency.
- **A transfer is one fact with two ends.** It cannot be edited on one side (`transferSideCannotBeEdited`); it is deleted as a pair, from either end. Both accounts must differ and both must be open. A same-currency transfer must move the same amount at both ends, so it cannot quietly create or destroy money.
- **Two currencies keep both amounts, and the conversion is the user's own statement.** A cross-currency transfer requires the amount that arrived, stores each side in its own account's currency, and records the implied rate as `origin: "userEntered"`. No rate is fetched and none is invented: the evidence says what the user recorded, and it sits on both ends of the pair.
- **An account with history is archived, never deleted.** Deleting an account with recorded movements is refused with `accountInUse`, so no movement loses its account (rule 4.6). An archived account keeps its name reserved and its history intact, and it cannot take a new movement until it is restored.

## Effect on the plan

Transfers now exist, so the register can record money moving between the user's own accounts without pretending it left or entered their world. FIN-08 (reconciliation) reads the same rows and the same calculated balances; FIN-09's budget-versus-actual is untouched, because a transfer carries no category and is never income or expense.

## Archive

Format 7 adds the accounts and the transfer direction. What each format carries: 1 the Phase 1 records; 2 the FIN-04 financial categories; 3 the FIN-03 income sources, expectations and receipts; 4 the FIN-05 budgets and allocations; 5 the FIN-07 register's description on every movement; 6 the FIN-07 amendment audit; 7 the FIN-19 accounts and the transfer direction on each end of a pair. Accounts restore before the movements that reference them, and a file that does not hold together is refused at validation rather than restored half-linked: a transfer with no counterpart, a transfer pointing at something that is not a transfer, a direction on something that is not a transfer, a movement pointing at an account the file does not contain, and a duplicate id are each named. A format 6 file carries no opinion about accounts, so a restore leaves the local accounts in place. A merge skips a movement whose account was skipped, so a pair is never restored into an account the user chose not to take.

## Tests

`Tests/AccountTests/FinancialAccountTests.swift` covers AC-1, AC-2 and AC-5 at the store level: an account created from what the user types, the name and length rules, names unique regardless of case, only supported currencies, an opening balance and its date only together, the opening balance replaced or cleared, a balance that adds the account's own movements, a balance per account and per currency, movements before the opening balance left out and counted, a movement with no account still allowed, a movement refused in another currency or against a missing account, an account with movements that cannot be deleted, an empty account that can, archiving that keeps the history and the balance, an archived account refused a new movement, and an archived name that stays reserved.

`Tests/AccountTests/TransferTests.swift` covers AC-3, AC-4 and AC-6: the pair's shape and its mutual links, a transfer that adds nothing to income, expenses or any category, both balances moved by the same amount in one currency, a side that cannot be edited, a pair that is deleted from either end, a cross-currency transfer that keeps both amounts and its user-entered evidence on both ends, no evidence for a same-currency transfer, the received amount required across currencies and required to be in the destination currency, a same-currency transfer that cannot gain or lose money, two accounts that must differ and both be present, an archived account refused, a missing account refused, a description and a positive amount required, a closed period refused, a pair that cannot be deleted while either side is closed, and a reconciliation test that walks every account and asserts its balance is exactly the opening balance plus the movements recorded on it.

`Tests/AccountTests/FinancialAccountArchiveTests.swift` covers the archive side: format 7 knows the accounts, accounts and transfers survive a restore with their evidence and balances, a format 6 file leaves local accounts alone, merge is idempotent, and each way a pair can fail to hold together is refused by validation and by decode.

Updated for this stage: the five archive tests that assert `ArchiveCodec.currentFormatVersion` move from 6 to 7 (FinancialCategory, Income, Budget, Transaction and FinancialAccount); `Tests/AccountTests/SchemaExpectations.swift` gains `AccountSchemaV6` and moves the current version to 6.0.0, with the schema and stage counts derived from the list; `FinancialCategoryTests` gains the V6 record delta of one; `TransactionTests.aTransferIsRefusedUntilThereAreFinancialAccounts` becomes `aSingleSidedTransferDraftIsRefused`, which asserts the refusal that replaced it; `TransactionAmendmentTests` regains the pair case, a transfer removed as a pair by amendment and edited on neither side; and `TransactionRecoveryTests` gains the V5-to-V6 step in its staged-migration test plus a test that a transfer pair survives a relaunch, with both ends, their directions, their accounts and both calculated balances intact.

## What this stage leaves alone

- **The strict refund freeze is unchanged.** An expense that has refunds still cannot change its amount, currency or category; that decision, and why the amount is frozen with them, is recorded in [FIN-07-REVIEW-FIXES.md](./FIN-07-REVIEW-FIXES.md). An account on a movement is not part of the freeze: it is a separate fact about where the money moved, and the refund's own account is not required to match the expense's.
- **The completed-period amendment path is unchanged.** A correction still needs a reason, still writes one audit row, and still travels in the archive. A transfer is the one addition: because it is a pair, removing one end by amendment removes both and writes an audit row for each, and editing one end is refused with `transferSideCannotBeEdited`.

The accounts and transfer screens are not exercised by a UI test; the rules above are covered at the store level, the same standard the previous stages were accepted at. The staged migration is exercised in CI: `TransactionRecoveryTests.aStoreWrittenAtVersionFourOpensAtTheCurrentVersionAndKeepsItsRows` writes a store with version 4's frozen record types and opens it through the plan, asserting that the rows survive, that each version's record set gains exactly what its stage adds, and that an amendment and a transfer pair both work on the migrated store. The store the published v0.2.594 build wrote is covered by its own test: that build shipped version 3, the plan freezes version 3 at that shape, and `ShippedStoreOpensTests` opens the store the tag's own definitions wrote, committed as `Tests/Fixtures/v3-store` by the `v3 store fixture` workflow, from version 3 to version 6.

## What the recovery tests prove

The recovery tests prove ordering, not rollback. They show that an unsaved change leaves nothing behind and that a refused write leaves the store as it was, and that is the evidence for AC-6. They do not simulate a process death or a partially completed write, and nothing here claims they do: the write path's guarantee is ordering, every step that can throw runs before the first mutation, not a rollback path. The decision on 10 December 2026 was to keep the ordering tests as the AC-6 evidence and not to add a fault-injection seam.

## A closed period's totals move when it is corrected

The register has no completed snapshot, so a period's actuals are calculated from the movements as they
stand. An amendment to a completed period therefore changes what that period reports, and the audit row
is the record of why: what the movement was, what it became, and the reason the user gave. This is a
product-visible behaviour rather than an implementation detail, and it is the trade the register makes
instead of freezing a snapshot it does not have. The design and its tests are in
[FIN-07-REVIEW-FIXES.md](./FIN-07-REVIEW-FIXES.md).

All of it is automated passes, awaiting owner acceptance. Nothing is device-verified.
