# FIN-07 review, second pass: the refund freeze and the archive

A second review of the merged FIN-07 register (head `9d7712ad`) found two defects in what had
shipped. This PR fixes both. It is a follow-up to FIN-07 that lands after FIN-19, so it is written
against FIN-19's code: `AccountSchemaV6` at 6.0.0 and archive format 7, with accounts and transfers
in place. Neither defect adds a record, a field or a file version, so this PR moves no schema
version and no archive format.

## Finding 1: the freeze did not cover the kind

**What was wrong.** An expense that refunds point at was frozen in amount, currency and category,
and the freeze was written out twice: once in `TransactionManagement.update` for an open-period
edit, once in `TransactionAmendmentManagement.amend` for a correction to a closed one. Neither copy
compared the kind. A draft that kept the amount, the currency and the category and changed `kind`
from `expense` to `refund` therefore passed the freeze, passed validation (a refund of the same money
in the same currency and category, naming another expense), and was written. The movement was then a
refund while refunds still named it, which is the one thing a refund must not be: it had to name an
expense. The register counted that money twice as well, because the new refund offset another
expense while the refunds pointing at it no longer had an expense to reduce.

**What it is now.** One check, `TransactionManagement.assertRefundFreezeHolds(_:against:in:)`,
called by both paths, comparing kind, amount, currency and category. Putting it in one place is the
point rather than a tidy-up: the two paths held the same three comparisons written out separately,
which is exactly how one of them could have gained a fourth field and the other not. The freeze
itself is unchanged in what it protects. Words, note, date and account stay editable, and removing
the refunds frees the movement.

**Why the kind belongs in the freeze** rather than refusing only the refund-shaped change: every
field a refund has to agree with, and the kind that makes those refunds mean anything, is fixed while
the refunds exist. A refund names an expense in the same currency and category for no more than that
expense records; change the movement's kind and every refund naming it is naming something else.

**Tests.** `TransactionTests.anExpenseWithRefundsCannotBecomeARefund` and
`TransactionAmendmentTests.aCorrectionCannotTurnAnExpenseIntoARefund`. Both build the change so that
it would be accepted on its own, so the refusal proves the freeze and not a validation error: the
refund they would write is in the same currency and category as its target, smaller than it, and
dated inside the period. Both then assert the movement is still an expense and that its refunds still
name it; the amendment test also asserts no audit row was written, so a refused correction leaves
nothing behind.

## Finding 2: a file could carry refunds the register would refuse

**What was wrong.** `ArchiveCodec.validate` checked that a refund's linked id existed in the file and
nothing else. A backup could therefore carry a refund naming an income receipt or a transfer, a
refund in a different currency or category from the expense it offsets, or refunds adding up to more
than that expense, and a restore or a merge would write them. Creation refuses all of those
(`refundTargetMustBeAnExpense`, `refundMustMatchTheExpense`, `refundExceedsTheExpense`), so the
archive was the one door into the register that skipped the rules that keep a refund honest.

**What it is now.** `validate` holds a file to the same rules, for every refund in it:

- it names an expense at all;
- the movement it names is an expense;
- its currency is the expense's currency;
- its category is the expense's category;
- the refunds against one expense do not add up to more than that expense records.

Each failure is one readable line, and the file is refused as `ArchiveError.integrity`. Both
`ArchiveImporter.replace` and `ArchiveImporter.runMerge` call `validate` before touching the store, so
a restore and a merge both refuse it and neither writes anything.

A merge can also overdraw an expense the store already holds: a file whose own refunds are sound,
merged onto a store that has refunds of its own against the same expense. `ArchiveImporter.merge`
therefore checks the merged result once more before the single save, for the expenses the file
touches: the refunds in the store after the merge may not add up to more than the expense records. A
refusal throws before the save and the catch rolls back, so the store is left as it was. Only the
expenses the file touches are checked, so a merge cannot fail over a part of the store the file says
nothing about.

The check is a projection, not a dry run: it works out what the merge would leave from the file, the
store and the caller's conflict choices, and it runs before `runMerge` writes anything. That ordering
is the point. `runMerge` inserts as it goes, so a check placed after it would already have changed the
context, and the refusal would then rest on a rollback discarding objects that had been inserted,
which is not something this codebase can promise. Because the check does not write, `previewMerge`
runs it too: a merge that would overdraw is refused in the preview as well as in the merge.

**Tests.** `TransactionArchiveTests`, one per rule plus the cross-store case: a refund that names no
expense, one that names a receipt, one in another currency, one in another category, one that takes
the refunds past the expense, and a merge onto a store whose own refunds make the file's refunds
overdraw. Each asserts the readable line and that decoding the file throws `ArchiveError.integrity`;
the merge case asserts that both the preview and the merge refuse, and that the store still holds
exactly the two movements it held before, so a refused merge writes nothing.

## What this does not change

- **The strict refund freeze is not relaxed.** Amount, currency and category stay frozen and the kind
  joins them. Nothing that was refused before is allowed now.
- **No fault-injection seam.** The decision on 10 December 2026 was to keep the ordering tests as the
  AC-6 evidence and not to add a fault-injection seam. The recovery tests are untouched by this PR.
- **No schema version and no archive format.** Both findings are rules, not records: the record set is
  `AccountSchemaV6` as FIN-19 left it and the file stays format 7.
- **The version 4 fixture and the 0.2.594 store.** The version 4 fixture cannot reproduce a store
  written by 0.2.594, because that build shipped version 3, not version 4, and the fixture is written
  with this repository's frozen version 4 types. The released store has its own test instead:
  `ShippedStoreOpensTests` opens the store v0.2.594 wrote, committed as `Tests/Fixtures/v3-store` by the
  `v3 store fixture` workflow from the tag's own definitions, and the plan carries it from version 3 to
  version 6. Nothing here changes the refund rules either way.

## What the recovery tests prove, and what they do not

They prove ordering, not rollback. `TransactionRecoveryTests` shows that an unsaved change leaves
nothing behind and that a refused write leaves the store as it was, and that is the evidence for
AC-6. They do not simulate a process death or a partially completed write, and nothing in this PR
claims they do: the write path's guarantee is ordering, every step that can throw runs before the
first mutation, not a rollback path.
