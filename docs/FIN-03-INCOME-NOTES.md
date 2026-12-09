# FIN-03 — income implementation notes

Implementation of issue [#78](https://github.com/melusi-k/account/issues/78) against the approved domain model (FIN-02, `docs/FINANCIAL-DOMAIN-MODEL.md`). These notes record the decisions the code makes where the model states a rule but not a mechanism. Nothing here changes an approved rule.

## Records and schema

- `IncomeSourceRecord` (§5.1), `ExpectedIncomeEventRecord` (§5.2) and `TransactionRecord` (§5.7) are new record types in `AccountSchemaV3`, added with a lightweight migration from `AccountSchemaV2`.
- `AccountCurrentSchema` is now the single name every container opens. A later record set moves that alias instead of renaming call sites in every test file again.

## Decisions

- **Pause is "no next expected date".** §5.1 has no pause field, so a paused source is one that is not ended and carries no next expected date: it keeps its history and produces no new expectations. Ending sets `isEnded` and an end date and never deletes an event or a receipt.
- **An irregular source may omit the expected amount.** Every other frequency requires one; a zero or negative amount is refused for all frequencies.
- **The period pair is denormalised on the event** and re-derived only when the event is redated (rule 4.1). A receipt derives its own period from its own date, so a late receipt belongs to the period it actually arrived in.
- **State is derived, never stored** (§5.2): expected, partly received, received, more than expected, missed. A missed expectation is not deleted: the gap is the information.
- **A receipt in another currency is counted in its own currency** and left out of the state comparison rather than converted with a rate FIN-03 does not own.
- **A completed period is history** (rule 4.10). Creating, editing or deleting an event or receipt dated inside a period that already has a completed account throws `completedPeriodRequiresAmendment`.
- **An event with money against it cannot be deleted**, and a source that has ended cannot produce new expectations.
- **`accountID` on `TransactionRecord` is optional** because manual accounts arrive with FIN-19. A receipt records what arrived without inventing an account.

## Archive

Format 3 adds `incomeSources`, `expectedIncomeEvents` and `transactions` as optional arrays. A format 1 or 2 file carries no opinion about income, so a Replace leaves local income records in place, exactly as format 2 treats financial categories. Referential integrity rejects a transaction pointing at an absent expectation, an expectation pointing at an absent source, and unknown frequencies or transaction kinds.

## Tests

`Tests/AccountTests/IncomeTests.swift` covers #78's five acceptance criteria plus validation and the V2 to V3 migration. `Tests/AccountTests/IncomeArchiveTests.swift` covers export, round trip, integrity rejection, replace, merge and the older-backup path. All are automated passes, awaiting owner acceptance; nothing here is device-verified.
