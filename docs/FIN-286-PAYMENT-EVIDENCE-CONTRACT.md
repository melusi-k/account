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

## Still open, for the next slice

- The attach, preview and remove screens, and the deletion hooks on the payment, commitment and
  account paths. Until they land, the sweep is what makes "deleted with the payment" true.
- Freezing the count into `MonthlyReviewPayloadV1`. The payload is JSON, so this is a format change
  and not a schema change; older payloads decode with no count and are shown as not recorded rather
  than as zero.
- Whether a total storage figure should be shown anywhere. Nothing in the product asks for one.
