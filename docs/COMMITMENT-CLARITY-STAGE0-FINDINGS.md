# Commitment Clarity — Stage 0 findings and implementation contracts

Status: approved product direction; technical contracts and implementation requirements documented 21 December 2026.
Parent: #283
Related: #285 Due this week; #287 Monthly review comparison; #286 Payment proof; #288 Shared bills; #159 weekly digest; #158 daily capture; #160 occurrence ledger; #85 monthly review; #11/#12 monthly answer and history semantics; FIN-15 #90 household.

This document records a repository-grounded gap analysis and the implementation contract. Product approval does not imply implementation completion. Each implementation PR must provide criterion-to-test evidence and pass required CI. No merge is authorised by this document.

## 1. Repository baseline and cross-cutting rules

Verified source areas include:
- `Sources/Account/DueThisWeek.swift`: current due read model and Commitments line.
- `Sources/Account/WeeklyDigest.swift`: weekly digest shares `DueThisWeekReader.horizonDays`.
- `Sources/Account/CommitmentOccurrenceCapture.swift`: derived occurrence state and oldest-first settlement allocation.
- `Sources/Account/MonthlyAccountEngine.swift` and `MonthlyAccountStore.swift`: eligible occurrence dates and working monthly-account entries.
- `Sources/Account/IncomeModels.swift`: `TransactionRecord` is the actual financial movement record and has commitment-level link, not transaction-to-occurrence attachment.
- `Sources/Account/AccountModels.swift` and schema policy: SwiftData schema is versioned; frozen schema versions must not be edited.
- `docs/COMMITMENT-INTELLIGENCE-CONTRACT.md`: confirms existing occurrence allocation is derived, not a persisted user-selected transaction-to-occurrence mapping.

Cross-cutting constraints:
1. Existing schedule, pause/end effective dates, accounting-calendar, currency, transaction and monthly-account semantics remain authoritative.
2. Do not duplicate commitments, expenses, payments or actual movements.
3. Do not infer user intent, payment, monthly answer, debt or settlement.
4. Completed account snapshots remain immutable; later changes use the existing amendment/version semantics where applicable.
5. Monetary arithmetic must use canonical decimal/minor-unit-safe operations, never binary floating point.
6. Any persistent model addition requires a new additive schema version, migration tests and archive/restore coverage. Never edit frozen schema definitions.
7. Private data remains private by default. Do not add cloud sharing, third-party upload, analytics payloads or permission prompts without explicit product approval.
8. Preserve accessibility, localization, VoiceOver and Dynamic Type.
9. Keep feature scope within #283; no scores, percentages, rings, streaks, ranking, budgets or spending-tracker behaviours.

## 2. #285 — Due this week

### Approved product contract
- Window is today plus the next six local calendar dates inclusive (seven dates total), not a rolling 168-hour interval. Recalculate when the local civil date changes.
- The headline names the earliest-due occurrence on the earliest due date and appends “and N more” when more occurrences are in the window. Tapping opens the complete due-this-week occurrence list.
- Full list order: due date ascending; same-date outstanding amount descending; alphabetical commitment name as final tie-breaker.
- For same-day amounts in different currencies, compare using Account's existing reliable conversion to primary currency. If conversion is unavailable/stale, use alphabetical order for those items; do not guess.
- Exclude overdue occurrences. They remain in the existing overdue/behind experience.
- Part-paid occurrence shows remaining unpaid amount. Exclude fully settled occurrences. Omit unknown amount rather than show zero.
- Each due occurrence is a separate row, including multiple occurrences of one recurring commitment. “N more” counts occurrences, not unique commitment definitions.
- Keep #159 weekly digest consistent with the shared horizon and occurrence eligibility.

### Findings from current code
- `DueThisWeekReader.horizonDays = 7` and `addingDays(horizonDays)` from today can represent today plus seven further dates (eight inclusive), contrary to the approved seven-date boundary.
- `occurrences(in:from:accountingDay:)` currently includes overdue occurrences from the open period.
- The reader currently iterates recurring commitments only; once-off commitments are not included.
- The current summary prioritises `isBehind`, includes behind counts, and the line labels overdue content; this conflicts with the approved upcoming-only surface.
- Current ordering is date/name/ID and does not apply outstanding amount or currency conversion.
- The occurrence carries `amount` (original commitment amount), while `CommitmentOccurrenceState` already exposes `outstanding`; the read model must use remaining amount.
- Current `DueThisWeekLine` opens `CommitmentDetailView`, not the complete occurrence list.
- #159 reuses the horizon, so changing the shared constant without digest regression tests could alter notification behaviour.

### Required implementation changes
1. Define one explicit seven-civil-date boundary helper and reuse it in #285/#159. The inclusive end is today + 6 dates.
2. Build a single eligible occurrence read model for once-off and recurring commitments, reusing schedule, pause, ended, skipped, paid and partial-payment rules. Do not invent a parallel recurrence engine.
3. Exclude overdue, paused, skipped, ended and fully settled occurrences from this surface. Preserve the existing behind calculation for the weekly digest where it belongs.
4. Carry outstanding amount (optional) and currency on each row. Resolve primary-currency comparison through the existing exchange-rate service; on unavailable/stale conversion, apply deterministic alphabetical fallback.
5. Sort by date, comparable outstanding amount descending when comparison is valid, then normalized name and stable ID. Specify deterministic handling when only one of two currencies converts.
6. Build a complete due-occurrence list destination; headline summary shows first item and count of additional occurrences. Headline tap opens that list.
7. Verify #159 notification body/eligibility remains aligned without changing its separate behind/unallocated sections.
8. Refresh at local date/timezone boundary using existing app lifecycle refresh patterns; do not add polling.

### Acceptance/test evidence
- Exactly seven inclusive local dates; excludes day eight; date rollover refresh.
- DST transition, month/year boundary and leap day.
- Once-off, weekly, fortnightly and multiple same-week occurrences.
- Paused, skipped, ended, fully paid, partially paid, unknown amount and late-payment cases.
- Same-day same-currency amount ordering; mixed-currency conversion; unavailable/stale rate fallback; deterministic ties.
- Overdue excluded from #285 but still correctly represented in #159/behind surface.
- Summary count counts occurrences; tapping opens full list and selected occurrence detail.
- Regression tests prove #159 and #285 share boundary/eligibility without changing unrelated digest semantics.
- VoiceOver and Dynamic Type; no misleading zero, score or urgency language.

## 3. #287 — Monthly review comparison

### Approved product direction
- “Answered X of Y” counts eligible commitment occurrences, not unique commitment definitions.
- Skipped occurrences are excluded from numerator and denominator and displayed separately.
- An answer is explicit saved monthly-account outcome: Kept, Partly kept or Not kept. Payment activity alone is never an answer.
- Open-period eligibility follows existing PRD-001 occurrence lifecycle rules. Completed periods retain immutable snapshots.
- Show factual current-period and immediately preceding-period counts, number still to answer and separate skipped count. No percentage, score, streak, ranking or judgement language.
- If no valid comparable previous-period snapshot exists, state comparison unavailable; do not fabricate a baseline.

### Approved aggregation rule (user confirmation received 21 December 2026)
Retain one user-facing monthly answer per commitment entry. When that explicit answer is saved, count every eligible, non-skipped occurrence represented by that entry as answered in the aggregate occurrence counts. This is an aggregation rule for the comparison projection; it does not claim the user answered each occurrence separately and does not introduce per-occurrence prompts. Skips remain occurrence-specific and excluded from numerator and denominator, and are reported separately. This preserves the established monthly review interaction while keeping the comparison denominator occurrence-based.

Before coding, validate this against:
- `MonthlyAccountEngine.eligibleOccurrences` date sets.
- `WorkingAccountEntryRecord` answer key and save/resume behaviour.
- `CompletedAccountEntrySnapshotRecord.eligibleOccurrenceDatesJSON` and frozen answer.
- #11 explicit answer semantics and #12 immutable snapshot/amendment semantics.
If the existing entry can contain only one commitment-level answer, preserve that model; do not add per-occurrence prompts or schema fields. Record this approved aggregation rule in the implementation PR and criterion-to-test mapping.

### Required implementation changes after resolution
1. Create a pure comparison projection over eligible occurrence dates, explicit working answers, skipped occurrence state and the immediately preceding completed snapshot.
2. Define numerator and denominator precisely: denominator = eligible non-skipped occurrence dates; numerator = dates belonging to a commitment entry with an explicit saved answer under the approved aggregation rule; unanswered = denominator - numerator.
3. Keep skipped count outside numerator/denominator and avoid double counting when skip state and monthly entry coexist.
4. Current period uses live working state; previous period uses latest valid completed snapshot only. Do not compare an open prior period or silently compare a different accounting period.
5. Snapshot enough occurrence-level facts at completion to reproduce prior-period counts even if live commitments are edited, ended, paused or deleted later. Reuse existing immutable snapshot/version design; any additional persisted fields require schema migration and archive/restore coverage.
6. Expose factual counts and unavailable-baseline state to the UI. Do not add percent calculations or evaluative language.

### Acceptance/test evidence
- Recurring 4 occurrences with one explicit commitment answer follows approved aggregation rule and yields 4 answered occurrences.
- Once-off one occurrence; multiple commitments; mixed answer states; unanswered; skipped; partially kept; not kept.
- Skip excluded from numerator/denominator and counted once separately.
- Payment alone never changes answered count.
- Current-period changes update live count; completed-period snapshot remains fixed after edit/end/pause/delete.
- Prior baseline latest completed version, missing baseline, invalid/incomparable snapshot, reopened/amended period.
- Period boundaries and different accounting-day anchors.
- Tests map every acceptance criterion to engine/store/UI test; no historical inference.

## 4. #286 — Payment proof

### Approved product and technical direction
- Evidence belongs to an individual payment transaction, including each instalment; not to the commitment definition or whole period.
- Support camera capture, photo library and Files picker. Multiple attachments per payment. Optional; never block payment capture.
- Add evidence after payment. Remove mistakenly attached evidence with auditable add/remove events. Removal never reverses/deletes payment. Replacement is explicit remove plus add, not silent overwrite.
- Review shows factual states: “Proof attached” plus count; “No proof attached”; “Proof unavailable” if attachment metadata exists but bytes cannot be read. Tap available status to open.
- Private app-managed storage; follow existing backup/restore policy; no third-party upload or automatic household sharing.
- Completed review retains its original evidence-presence snapshot; later evidence changes are subsequent events and do not rewrite history. Current file availability may be shown as a current fact.
- Never log evidence contents or sensitive metadata.

### Repository findings
- `TransactionRecord` is the authoritative actual movement record and is linked to commitments at commitment level. Do not store binary data directly in this model or mutate a transaction to represent evidence.
- Existing SwiftData schema is versioned/frozen; adding attachment metadata requires an additive schema version and migration.
- Existing archive/restore paths must be extended for metadata and managed files, or a documented explicit exclusion/recovery behaviour approved before implementation.
- Existing completed monthly-account snapshots are immutable and versioned. Evidence status shown historically must be snapshotted, while file availability is a separate current state.
- No evidence attachment model/storage lifecycle is established by the inspected transaction model; this feature requires a dedicated design.

### Required technical contract before implementation
1. Define attachment metadata model with stable attachment ID, transaction ID, opaque relative storage key, media type, original filename (privacy reviewed), byte size, content hash, created/removed timestamps and lifecycle state. Do not persist absolute paths.
2. Define private app-managed file layout and file protection class suitable for sensitive financial documents; verify iOS data protection and backup flags. No public URL, shared container or cloud service by default.
3. Set explicit supported MIME/UTType allowlist, per-file maximum size, per-payment attachment count and total storage budget. UI must report unsupported/oversize/failed import without losing payment.
4. Camera and Photos picker import into managed storage; Files picker uses security-scoped access and copies bytes into managed storage. Handle cancellation, permission denial, corrupt files, duplicate content and interrupted copy atomically.
5. Add immutable evidence events (attached/removed) with actor/device/time and reference; preserve audit metadata after bytes are deleted. Do not preserve removed private bytes unless separately required by backup policy.
6. Define backup/restore: include encrypted/private evidence bytes and metadata in a consistent archive snapshot, validate hashes and transaction references before restore commit, and roll back partial restore. If current backup cannot support binary payloads safely, explicitly exclude proof from backup with user-visible restore limitation before release; do not silently omit.
7. Define deletion/orphan cleanup: transaction deletion/amendment follows transaction history rules; attachment removal marks audit event and schedules safe byte deletion; startup/background sweeper handles orphaned files and missing bytes idempotently.
8. Add an immutable evidence summary to completed review snapshot (at minimum count/presence as at completion) while current availability is read live. Do not rewrite completed snapshots.
9. Exclude contents, filenames, hashes, paths and financial metadata from logs/analytics/crash breadcrumbs. Redact errors.
10. New schema version, migration, archive round-trip, failure atomicity, storage exhaustion and file protection tests.

### Acceptance/test evidence
- Multiple attachments on one payment; independent evidence on separate instalments.
- Add later; remove; replace as remove+add; audit remains; payment remains unchanged.
- Camera/photo/Files import; picker cancel/denied; security-scoped file; unsupported, too-large, corrupt, duplicate, zero-byte and interrupted copy.
- Missing/corrupt/unreadable file yields “Proof unavailable”, not “No proof”.
- Backup/restore round trip and hash verification; partial restore rollback; migration from current schema.
- Completed snapshot status remains fixed after add/remove; current availability accurately reports missing file.
- Orphan cleanup idempotent; storage quota handling; privacy log inspection.
- VoiceOver and Dynamic Type; payment entry always works without evidence.

### Addition (21 December 2026): what has shipped since this section was written

This section's repository findings describe the tree before #286 landed. Evidence has since shipped, in #330, #334, #345 and #346, and it shipped a different design from the one this contract specifies. That is recorded here so the document does not describe a repository that no longer exists. The findings and the technical contract above are unchanged, and which design stands is the owner's decision.

What is on main now:
- `Sources/Account/PaymentEvidence.swift` stores evidence as files in a directory named after the payment's own id, with a small manifest beside them. There is no stored schema and no migration: attaching evidence changes no persisted model. That is deliberate and stated in the file, because a schema version is the one thing in this app that can make someone's store unopenable.
- The limits are three files per payment at 8 MB each, JPEG, PNG, HEIC and PDF. A file that is neither is refused rather than stored unreadable, and an oversize file is refused rather than downscaled.
- Evidence hangs off the payment movement and nothing else, so it is answered per payment, including per instalment.
- The review surfaces state "Proof attached to N payments", "No proof attached", and the completed review states what was attached when that period was completed (#345, #346).

Still open against this contract whichever design stands: immutable add and remove events with actor and time; a frozen evidence summary inside the completed snapshot's own contract; backup and restore including the bytes, or a documented and user-visible exclusion; an orphan sweeper with hash verification; and the storage budget decision. The recommendation put to the owner is the shipped design kept, with evidence carried in the backup archive.

Decision required from the owner: whether the shipped file-and-manifest design is the implementation of this contract, with the open items above built onto it, or whether it is replaced by the schema-backed metadata model specified above. Nothing in the implementation sequence in section 6 should assume either answer until that is stated.

## 5. #288 — Shared bills

### Approved product direction
- Shared obligation is a separate allocation/obligation record linked to an existing commitment/payment where appropriate; no duplicate commitment or expense.
- Record actual payer (“I paid” / “Someone else paid”), participating household members and explicit per-person responsibility amounts.
- Equal split is a helper only; persist explicit fixed shares with deterministic minor-unit rounding that reconciles exactly to total.
- Support partial payment and partial settlement; show “Owed to you” and “You owe” with per-person detail.
- Settlement is explicit; no automatic transfers or debt settlement.
- Personal records and proof remain private by default; sharing is explicit and scoped.
- Align with FIN-15 #90 roles/security. Attribute creation/edit/payment/allocation/settlement to actor and timestamp. Member removal revokes access while preserving history; ownership transfer explicit; offline conflicts deterministic.
- Balances derive only from explicit allocations, payments made on behalf of participants and recorded settlements. Never infer debt.
- Optional reminders, debtor-only, with each participant's own consent.
- Post-payment allocation/participant changes require explicit adjustment and audit event. Preserve history after commitment ends.
- Same currency as obligation; cross-currency settlement requires explicit conversion under existing Account rules.
- No collection, processing or money transfer.

### Repository/dependency findings
- FIN-15 #90 is still an open prerequisite for household identity, roles, invitations, access enforcement, revocation, audit, sync and offline conflict model.
- Existing `TransactionRecord` and `CommitmentPayments` are actual-money sources. Shared allocations are responsibility/debt records and must not create duplicate expense transactions or inflate commitment settlement.
- Current transaction-to-commitment link is not a participant allocation model. Do not overload it with household member IDs or shares.
- Shared bill implementation before household security/sync is ready would create an unsafe local-only model and likely require replacement.
- Payment proof is explicitly private by default and must not become shared through shared obligation linking.

### Required changes and gated sequence
1. FIN-15 #90 must first define household ID/member identity, role matrix, owner/admin/member authority, invite acceptance, access enforcement, removal/revocation, ownership transfer, audit event, offline conflict strategy and backend row-level security.
2. Specify whether shared obligations can be created only by owner/admin or any member; require explicit member participation and authorization for each operation.
3. Define obligation record linked to existing commitment; explicit allocation records; payment attribution; settlement records; immutable event/audit stream. Keep obligation totals and actual transactions separate.
4. Define balance equations and invariants for payer vs participants, self-share, reimbursements, multiple payers, partial payments, partial settlements, overpayment, refunds, changed allocation and removed member.
5. Equal split writes explicit minor-unit amounts; deterministic remainder allocation must be documented (stable member ordering or explicit user assignment) and sum exactly to total.
6. Define conflict resolution for simultaneous edits/payments/settlements with no lost updates or double settlement; idempotency keys and server-authoritative ledger required where synced.
7. Define reminder consent, recipient, cadence, cancellation when settled, and no reminders to non-debtors.
8. Cross-currency settlement conversion captures rate, timestamp, source and rounded converted amount; no silent conversion.
9. Preserve history when commitment ends or member is removed; enforce privacy of personal transactions and proof.
10. Do not implement shared-bill persistence/UI until #90 security and sync acceptance tests pass and household owner/security approval is recorded.

### Acceptance/test evidence
- Authorization matrix for owner/admin/member; backend denial tests, not just UI.
- Personal data inaccessible to other members by default; explicit share/unshare; evidence never auto-shared.
- Allocation arithmetic exact in minor units for even/uneven splits and zero/negative invalids.
- “I paid” and “Someone else paid”; multiple participants/payers; partial pay and settlement; outstanding balances in both directions.
- Overpayment/refund and allocation-change adjustments explicit and auditable.
- Member removal revokes current access but preserves historical actor/member identity; ownership transfer explicit.
- Concurrent offline edits/payments/settlements, replay/idempotency, conflict resolution, no duplicate transaction or double settlement.
- Reminder opt-in per debtor; cancel on settlement; no reminder to others.
- Cross-currency conversion evidence and unavailable-rate rejection.
- Commitment end does not erase shared obligation; no duplicate expenses or commitment settlement double-counting.

## 6. Delivery sequence and PR boundaries

Stage 0: this contract plus explicit resolution of #287 answer aggregation. Stage 0 documentation is not implementation.

Implementation should be separated:
- PR A / #285: correct shared seven-day horizon, occurrence projection, summary/list UI, tests and #159 regression. Can proceed independently after contract review.
- PR B / #287: comparison projection and UI after the commitment-answer-to-occurrence aggregation rule is explicitly confirmed and snapshot semantics are tested.
- PR C / #286: attachment metadata/storage/import/view/history/backup integration after storage limits and archive behaviour are specified; keep independent from #288.
- PR D / #288: blocked until #90 prerequisite complete; do not create a local-only implementation PR ahead of security/sync design.

Each implementation PR must include: linked issue; scope/non-goals; criterion-to-test matrix; schema/migration/archive evidence if persistent; privacy/security review; CI checks; manual device evidence where platform picker/file protection/notifications require it. No implementation PR is considered complete solely because it compiles.

## 7. Stage 0 completion status

- #285 product decisions approved; implementation findings and required changes documented.
- #287 product direction and commitment-level-answer-to-occurrence aggregation rule explicitly approved; implementation may proceed after validating existing answer and snapshot semantics.
- #286 product direction approved; technical implementation requirements documented; storage/backup limits must be decided in implementation contract before code.
- #288 product direction approved; implementation remains blocked by FIN-15 #90 and its security/sync gate.
