# BL-01 — Domain model and persistence contract

**Status:** Owner-approved BL-01 V1 contract baseline — 30 November 2026  
**Scope:** Local-first Phase 1 commitment, working-account and immutable-history persistence  
**Implementation status:** Five owner decisions approved on 30 November 2026. SwiftData V1 implementation and persistence tests are now authorised within BL-01; implementation and CI evidence remain pending.

## 1. Design invariants

1. A commitment is the mutable source record. An unfinished account resolves current commitment details and current eligibility according to the approved unfinished-account rules.
2. A completed account is a self-contained immutable snapshot. It must not depend on a live commitment or category remaining present.
3. A working account is created only when the user starts accounting for a period that has eligible commitments. Empty periods do not create account/session records.
4. Every answer is associated with one commitment identity within one working account version. A commitment receives at most one overall answer per accounting period version, regardless of occurrence count.
5. A confirmed answer and note survive relaunch. An unanswered item is not interpreted as a negative answer.
6. Reopening a completed account creates a separate working amendment. It never edits the completed version.
7. Stable IDs are generated once and preserved through edits, archive export/import and history. Similar names never establish identity.
8. All persisted dates are local civil dates, not instants. Money is decimal-safe and retains original currency.
9. Persistence operations that change the account's logical state must be atomic at the transaction boundary; incomplete writes must not be reported as saved.
10. No product model may encode unresolved time-zone/DST travel policy by silently converting a civil date to a UTC instant.

## 2. Proposed V1 record catalogue

Use SwiftData models for durable records, with small Codable value types for immutable nested values where SwiftData relationship semantics are unnecessary. Names below are logical contract names; exact Swift type names may be refined during implementation without changing meaning.

### 2.1 Commitment

Mutable source record for a user's commitment.

| Field | Representation | Rule |
|---|---|---|
| id | UUID | Stable, unique, never regenerated on edit |
| name | String | Required; preserve user-entered value |
| categoryID | UUID | Required reference to a category identity |
| kind | enum: onceOff / recurring | Required |
| dueDate | CivilDate? | Required for once-off; first scheduled due date for recurring |
| activationDate | CivilDate? | Required for recurring; independent of first due date |
| recurrence | RecurrenceRule? | Required for recurring; absent for once-off |
| amount | DecimalAmount? | Optional; explicit zero differs from absent |
| note | String? | Optional |
| createdAt / updatedAt | Date instant | Audit timestamps only; not eligibility dates |
| effectiveEndDate | CivilDate? | Nil while active; effective end boundary for ended records |
| status | derived or stored enum | Must be consistent with effectiveEndDate; never independently contradictory |

For once-off records, dueDate determines period eligibility, not createdAt. For recurring records, dueDate is the immutable recurrence anchor and activationDate separately gates eligibility. Recurrence is evaluated from the original anchor, never from a previously adjusted occurrence.

### 2.2 Category

Stable identity plus mutable current label.

| Field | Representation | Rule |
|---|---|---|
| id | UUID | Stable identity |
| kind | enum: starter / custom | Starter identities are seeded deterministically |
| canonicalKey | String? | Stable key for the four starter categories |
| name | String | Current display name |
| createdAt / updatedAt | Date instant | Audit timestamps |

Starter categories: household, car, groceries, financial. Custom category rename changes only the current label. Deletion is blocked while active commitments reference it; reassignment is explicit. Completed snapshots retain the category identity and historical label as recorded at completion. Archive import must not equate categories by name alone.

### 2.3 RecurrenceRule

A value associated with a recurring commitment.

| Field | Representation | Rule |
|---|---|---|
| frequency | enum: weekly / fortnightly / monthly / yearly | Required |
| anchorDate | CivilDate | Must equal the commitment's first due date |
| anchorDay / anchorMonth | integer? | Persist original calendar anchor needed for month/year recurrence; never overwrite with a clamped occurrence |
| interval | positive integer | V1 values: 1 for weekly/monthly/yearly, 2 for fortnightly; retain explicit field only if useful for extensibility |

Occurrence generation is deterministic from the original anchor and target period. Monthly/yearly short-month adjustment clamps each calculated occurrence to the target month's last valid day without drifting the anchor. Weekly/fortnightly cadence is based on the original anchor, not resume date.

### 2.4 CommitmentPauseInterval

Dated pause history, preferably a child record with its own stable UUID.

| Field | Representation | Rule |
|---|---|---|
| id | UUID | Stable |
| commitmentID | UUID relationship | Must reference a recurring commitment |
| startDate | CivilDate | Inclusive |
| endDate | CivilDate? | Exclusive; nil means currently open |
| createdAt | Date instant | Audit only |

Overlapping/touching intervals are normalized into a consolidated interval before persistence or by a deterministic domain normalization service. An open pause ended by commitment termination is closed at the effective end date. Original recurrence anchor is unchanged. Preserve sufficient history to reconstruct eligibility and audit the user's pause actions; if normalization would erase user-action history, retain action events separately rather than lose provenance.

### 2.5 AccountingPeriod

An immutable identity/value for a period, not by itself an account/session.

| Field | Representation | Rule |
|---|---|---|
| id | UUID or deterministic period key | Unique for a user's accounting calendar and inclusive start/end |
| startDate | CivilDate | Inclusive |
| endDate | CivilDate | Inclusive |
| accountingDayAtCreation | integer 1–31 | Captures the calendar setting used to create this period |
| calendarRuleVersion | integer | Version of boundary algorithm used |

The persisted range is explicit. Periods are continuous and non-overlapping. The next period starts the day after the prior period ends. If a selected day does not exist, use the month's last valid day. A change to the accounting-day preference does not rewrite the currently open period; the next period is the continuous transition period defined by the accepted rule.

Do not create a durable AccountSession merely to represent an empty period. A lightweight period value can be calculated when needed.

### 2.6 WorkingAccount

Mutable, resumable work for one period/version.

| Field | Representation | Rule |
|---|---|---|
| id | UUID | Stable per working version |
| periodStartDate / periodEndDate | CivilDate | Immutable for this version |
| versionNumber | positive integer | First version = 1; increments for each explicit reopen |
| status | inProgress / completed | A completed working account is not mutated; completion produces a snapshot |
| parentSnapshotID | UUID? | Set for an amendment opened from a completed snapshot |
| startedAt / updatedAt | Date instant | Audit timestamps |
| completedSnapshotID | UUID? | Set only after successful atomic completion |

Unique constraint: one current in-progress working version per period lineage. A completed original version and an unfinished amendment may coexist. Repeated completion attempts must resolve idempotently to the same completed snapshot unless the user explicitly starts a new amendment.

### 2.7 WorkingAccountEntry

One row per currently eligible commitment in a working account.

| Field | Representation | Rule |
|---|---|---|
| id | UUID | Stable for the lifetime of this working entry |
| workingAccountID | relationship | Required |
| commitmentID | UUID relationship | Stable source identity |
| answer | enum? kept / notKept / partlyKept | Nil means unanswered |
| note | String? | Optional; retained when answer changes |
| lastSavedAt | Date instant | Updated only after durable save |
| eligibilityEvidence | optional value | May store eligible occurrence dates/reason for diagnostics; must be recomputable and must not become an independent source of truth |

Unique constraint: (workingAccountID, commitmentID). If an edit removes a commitment from eligibility, remove its working entry as required by AC-010/021a; if eligibility changes but remains eligible, preserve its answer/note. When a newly eligible commitment appears in an unfinished account, add an unanswered entry. The displayed commitment details resolve from the live source commitment while the account remains unfinished.

### 2.8 CompletedAccountSnapshot

Immutable, self-contained record created atomically when all eligible entries have answers.

| Field | Representation | Rule |
|---|---|---|
| id | UUID | Stable immutable identity |
| periodStartDate / periodEndDate | CivilDate | Inclusive range |
| versionNumber | positive integer | Version in period lineage |
| parentSnapshotID | UUID? | Prior completed version when this is an amendment |
| completedAt | Date instant | Completion timestamp |
| sourceWorkingAccountID | UUID | Provenance |
| snapshotFormatVersion | integer | Version of snapshot payload/structure |
| totalSummary | optional immutable value | Currency totals and conversion status only when applicable |

Snapshot must not rely on joins to mutable source records for historical display. A snapshot contains child CompletedAccountEntrySnapshot records.

### 2.9 CompletedAccountEntrySnapshot

Immutable copy of all fields needed to render and explain the completed entry.

- Original commitment UUID (for provenance only; not a live dependency).
- Commitment name, kind, category UUID and category label at completion.
- Once-off due date or recurring rule/anchor details relevant to the period.
- Eligible occurrence dates used for period amount calculation.
- Original amount and currency, including explicit zero vs absent.
- Answer and optional note.
- Converted amount, target currency, rounding precision and rate snapshot/exclusion reason where conversion applies.
- Snapshot schema/version marker.

Deleting, editing, ending or recategorising a source commitment must never mutate this record or its parent completed account.

### 2.10 AmendmentEvent

Append-only audit events for changes made in a reopened working version and its completion.

| Field | Representation | Rule |
|---|---|---|
| id | UUID | Stable |
| periodLineageID | UUID or stable period key | Links versions |
| fromSnapshotID / toSnapshotID | UUID? | Set when a new version is completed |
| workingAccountID | UUID | Working amendment provenance |
| occurredAt | Date instant | Timestamp |
| fieldChanges | ordered collection | Field-level before/after values, not just a free-text summary |

Each field change records entity identity, field key, typed/canonical before value and after value. Use a versioned, deterministic Codable representation for heterogeneous values; do not use untyped dictionaries. Events are append-only. A completed amendment does not overwrite its predecessor.

## 3. Civil dates and instants

Use a dedicated CivilDate value with integer year, month, and day, validated against the Gregorian calendar. Encode it canonically as ISO yyyy-MM-dd in archives and logs. In SwiftData, store either the validated canonical string or three integer columns; choose one representation consistently and add round-trip/order tests. Do not store a due date as midnight UTC or use Date for a date-only business concept.

Use Date (instant) for audit timestamps such as createdAt, updatedAt, savedAt and completedAt. Store instants in UTC semantics and render in the user's locale/time zone.

**Open product/platform gate:** the calendar/time-zone used to interpret local civil dates when the device travels or changes time zone, and DST gap/overlap behaviour for timed reminders, remains unresolved. The domain contract must keep date-only accounting independent of a UTC offset until that policy is approved. Reminder fire time is a separate instant/local-time scheduling concern.

## 4. Money representation

Define DecimalAmount as a canonical base-10 decimal string plus an ISO 4217 currency code. Parse to Decimal for calculations; never use Double or Float for money. Preserve absent amount separately from explicit zero. Validate entered precision against the currency's supported minor-unit metadata, but do not hard-code all currencies to two decimal places.

Keep original amount/currency on commitments and completed snapshots. Currency conversion metadata and per-rate-leg snapshots are part of the later BL-08 contract; BL-01 only reserves a versioned snapshot value so completion can preserve conversion evidence without changing the original commitment amount.

## 5. Relationships and deletion rules

- Category 1-to-many Commitment. Custom category delete is blocked while active commitments reference it; explicit reassignment precedes deletion.
- Commitment 1-to-many pause intervals. Only recurring commitments may have pause intervals.
- WorkingAccount 1-to-many WorkingAccountEntry. Delete/rollback of an unfinished account must not affect source commitments or completed snapshots.
- WorkingAccountEntry references a commitment by stable ID, but the working account's display is live-resolved while unfinished.
- WorkingAccount completion creates one CompletedAccountSnapshot and its immutable entry snapshots in one atomic transaction.
- CompletedAccountSnapshot 1-to-many immutable CompletedAccountEntrySnapshot.
- Snapshot parent/child version relationship is append-only; deleting a source commitment never cascades into snapshots.
- AmendmentEvent and field changes are append-only audit records. Do not cascade-delete completed history.
- Use explicit nullification/restrict semantics rather than accidental cascade deletion for relationships crossing source/history boundaries.

Indexes/uniqueness:
- Unique UUID primary identity for every persisted record.
- Unique (workingAccountID, commitmentID) for working entries.
- Unique period-lineage/versionNumber for completed versions.
- Index commitment category/status, due date, recurrence anchor, pause start/end, working-account status/period range, and snapshot period/completedAt as justified by actual query plans.
- Do not add redundant indexes before query needs are confirmed.

## 6. Transaction and recovery boundaries

1. Create/edit a commitment: validate all required fields and relationships, then persist the complete change atomically.
2. Save an answer: persist answer and note as one atomic operation; only then acknowledge save to the UI.
3. Reconcile an unfinished account after commitment/eligibility changes: update the eligible entry set in one transaction, preserving answers for entries that remain eligible.
4. Complete an account: verify all currently eligible entries have answers; construct the complete snapshot and entry snapshots; persist snapshot, amendment events and working-account completion link atomically. If any write fails, the working account remains resumable and no partial completed snapshot is visible.
5. Reopen: create a new working version linked to the prior completed snapshot; never mutate that snapshot.
6. Relaunch: recover all confirmed in-progress data; detect/repair only incomplete uncommitted operations, never fabricate an answer.
7. Archive Replace/Merge: out of scope for BL-01 implementation; imported graph validation and rollback remain BL-09.

## 7. Schema and migration strategy

- Introduce AccountSchemaV1 with the first persisted product model; do not create an unversioned store.
- Use SwiftData's explicit versioned schema/migration-plan mechanisms supported by the selected Xcode SDK.
- Every schema change increments the schema version and includes an upgrade test from the immediately previous released schema/store fixture.
- Keep archive format version independent from SwiftData schema version.
- Fixtures must cover populated commitments, custom categories, recurrence/pause history, unfinished accounts, answers/notes, completed snapshots and amendment chains.
- Migration failure must not destroy the last readable store; document the recovery/failure behaviour and verify with an interrupted/corrupt fixture where feasible.

## 8. Required tests before BL-01 can be marked done

- CivilDate validation, canonical encode/decode and ordering, including leap day.
- DecimalAmount absent vs zero, decimal round-trip, currency code and currency precision validation.
- Stable IDs survive edits and relaunch.
- Relationship integrity and category deletion/reassignment constraints.
- Recurrence anchor and pause history round-trip without date shifts.
- Working-account entry uniqueness and one answer per commitment per version.
- Answer + note saved together and retained after process termination/relaunch.
- Eligibility reconciliation retains answers for still-eligible entries and removes entries that become ineligible.
- Completed snapshots render correctly after source edit, category rename/delete and source commitment deletion.
- Reopen creates a distinct working version; prior snapshots remain byte/logically unchanged.
- Completion is atomic and idempotent under repeated taps/interruption.
- Amendment events retain typed field-level before/after values and chronological provenance.
- Schema V1 creation and upgrade from the prior supported store fixture (once one exists); migration failure preserves readable prior data.

## 9. Explicitly excluded from this contract

- Recurrence occurrence generation and accounting-period algorithm implementation (BL-02).
- SwiftUI commitment and monthly-account screens (BL-03/04/05).
- Exchange-rate provider, currency metadata source and conversion algorithm (BL-08).
- Backup/export/archive format and Merge/Replace execution (BL-09).
- Widgets, Live Activities, Watch and app lock (BL-10–13).
- Unresolved travel/time-zone/DST policy; do not silently choose a product rule here.

## 10. Owner-approved V1 decisions

The owner explicitly approved all five recommendations on 30 November 2026. They are binding V1 modelling decisions:

1. **Ended commitments:** retain ended commitments as source records in Phase 1. Exclude them from active-list visibility by status/effective end date. Hard deletion remains an explicit user action; completed snapshots remain independent.
2. **Deletion during unfinished accounting:** in the same logical transaction, delete the source commitment and remove its working-account entries. Do not retain a hidden active reference or add a deletion tombstone in V1. Completed snapshots remain self-contained and unchanged.
3. **Period lineage identity:** use a stable period-lineage key derived from the single-user primary accounting-calendar identity and the inclusive period start/end dates. Each working-account and completed-snapshot version receives its own UUID; reopening increments the version within that lineage.
4. **Pause provenance:** normalize overlapping/touching pause intervals for eligibility and persist the normalized intervals. Do not add separate append-only pause-action events in V1 because the current UI/acceptance baseline does not require a pause-action audit history. Revisit only if the product later exposes that history.
5. **Decimal canonical form:** persist a canonical base-10 decimal string paired with an ISO 4217 currency code. Parse to Decimal only at calculation boundaries. Preserve absent amount distinctly from explicit zero; never use binary floating point for money.

No separate deletion tombstone, pause-action event stream, archive/purge lifecycle, or per-occurrence financial answer is introduced by these decisions. These decisions approve the V1 contract baseline; they do not close the explicitly listed calendar/time-zone policy or later currency-provider gates.
