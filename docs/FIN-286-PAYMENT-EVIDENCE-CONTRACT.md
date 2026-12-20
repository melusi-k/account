# #286 payment evidence: approved contract

**Status:** approved by the owner on 20 December 2026. The delivery plan's #286 section listed its
decisions as "recommended direction, pending approval"; this file records what was approved and the
answers the plan asked for.

**Scope of the approval:** the storage and privacy direction, and freezing evidence-at-completion into
completed reviews. The plan's own stop conditions still apply: if implementation ever needs to upload
evidence, share it with a household member, or rewrite a completed period, it stops and comes back for
review.

## Approved rules

| Question the plan asked | Answer |
|---|---|
| Allowed file types | JPEG, PNG, HEIC, PDF. HEIC because it is what an iPhone camera writes. |
| Per-file size | 8 MB. A larger file is refused, never downscaled. |
| Attachments per payment | Three. |
| Total local storage budget | Three files at 8 MB, per payment. There is no separate global cap; the per-payment limits bound it. |
| Image downscaling / original retention | The original bytes are kept and nothing is resized. A receipt shrunk until it cannot be read proves nothing. Previews are rendered from the original. |
| Storage location | The app's own Application Support directory, under `PaymentEvidence/<payment id>/`, not Documents. |
| Encryption / file protection | Complete file protection where the platform has it: unreadable while the device is locked. |
| Upload | Never. Local only. |
| Backup / restore | The archive does not carry the files in this version. A restore leaves them behind, which is why completed history freezes the count and shows current availability separately. |
| Orphan cleanup | A sweep on launch deletes evidence for payments that no longer exist and drops entries whose file has gone. |
| Deleted payment, commitment or account | Deleting a payment deletes its evidence. Deleting a commitment or an account deletes the payments it holds, so their evidence goes with them. An amendment never touches evidence. |
| Offline after restore | The count survives in completed history; the files do not. An entry whose file is gone is shown as unavailable rather than silently dropped. |
| Migration approach | None needed. See below. |
| Freeze evidence-at-completion | A completed review records how many payments in the period carried evidence. The file is never copied into history. |
| Does evidence change a financial value | Never. Evidence does not verify a payment, settle an occurrence or change any amount. |

## Why there is no schema version for this

Evidence is files plus a small manifest in each payment's directory. There is no stored record, so
there is no record set change and no migration.

The alternative was a stored record, which would have meant a version twelve: freezing all twenty-two
model classes version eleven lists, adding the new record, and proving the climb from a store a
published build wrote. That proof is possible and this repository has the machinery for it, but it is
also the one change in this app that can leave someone's store unopenable, and it buys only the
convenience of a query. Reading a directory of at most three files is not worth that risk.

If a later slice needs a stored record, it is a version twelve with the full freeze and the fixture
workflow, not a shortcut.

## Where the freeze lives

The count is frozen in `MonthlyReviewPayloadV1.Line.evidenceCount`: the number of the line's payments
that carried a file when the period was completed. It is JSON in a payload that already exists, so it
is a format change and not a schema change, and a payload written before the field decodes with it
absent. Absent is shown as not recorded, never as zero, because zero is a fact about a period and
absent is a fact about an older file.

The live review line states the count as it stands now. Nothing in either states that the payment is
verified: the wording is "Proof attached to N payments", and a line with no payments says nothing at
all rather than zero.

## Still open

- Whether a completed review should also show current file availability beside the frozen count. The
  payload carries the count; the completed-review screen does not render payload lines yet, so there
  is nowhere to put the second half of that sentence until it does.
- Whether a total storage figure should be shown anywhere. Nothing in the product asks for one.

## Acceptance criteria, mapped

The issue's list, with what this slice answers and what it does not. A criterion is only claimed where
a named test or a named rule backs it.

| Criterion | Where it stands |
|---|---|
| A payment can be saved with no attachment exactly as it can today | Answered by construction: nothing in this slice touches the payment path. `PaymentEvidenceTests.anEmptyPaymentReportsNothing` covers a payment with no evidence. |
| A person can attach a photo or file using native pickers | Not in this slice. The picker is the next one. |
| Evidence is linked to the correct payment, including separate evidence for multiple part-payments | Answered: evidence is keyed by the payment's own id, so two part-payments have two directories. `attachingAPhotoStoresIt`, `removingOneFileLeavesTheOthers`. |
| Adding or removing evidence does not create, duplicate or alter a transaction or its amount | Answered: the store has no access to a context, a transaction or an amount. `removingOneFileLeavesTheOthers`, `deletingAPaymentDeletesItsEvidence`. |
| The monthly review shows proof attached, and unavailable files are not misrepresented | Partly. The store distinguishes present from unavailable (`aMissingFileIsReportedUnavailable`); the review line is the next slice. |
| No payment or monthly answer is inferred from an attachment | Answered: nothing in the store writes a payment state. |
| Completed monthly history remains immutable | Not in this slice. The payload freeze is the next one. |
| Local-first privacy, file protection, backup/restore, cancellation, deletion and orphan cleanup documented and tested | Answered for storage: this document, `theSweepDeletesOrphansOnly`, `theSweepIgnoresDirectoriesItDoesNotOwn`, `deletingAPaymentDeletesItsEvidence`. Cancellation and the picker are the next slice. |
| File content and sensitive metadata are excluded from logs, analytics and diagnostics | Answered: nothing here logs, and no file content or name leaves the device. |
| Schema migration, relaunch, missing-file and failure-recovery tests pass | Answered by there being no schema change at all, plus `aMissingFileIsReportedUnavailable` and `aDamagedManifestIsRebuiltFromTheFiles`. |
| VoiceOver, Dynamic Type and file preview accessibility | Not in this slice; there is no screen yet. |
