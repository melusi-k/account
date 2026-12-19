# Statement import: proving a batch is all-or-nothing (#212)

Stage 0 evidence for the statement import (#210), under the contracts in #211. This document records
what was measured, the exact APIs the measurement rests on, the two limits that shaped the
recommendation, and the write boundary Stage 1 should build.

Everything here is synthetic and in memory. Nothing in this work touches production Supabase, a real
statement, or the shipped write path.

## 1. What was proven, and what was not

Proven on the production schema (schema V10, `AccountCurrentSchema`), on the supported deployment
target, in the CI simulator:

- A statement-shaped batch of movements, historical amendments and provenance rows either persists
  completely or leaves nothing behind, when it is written by one context in one transaction with an
  explicit rollback before the failure is rethrown.
- An unrelated unsaved edit is neither saved nor discarded, provided the batch runs in its own
  context.
- A repeated source-row identity is refused before anything is written, and two legitimate rows that
  share a date, an amount and a description both survive.

Not proven, and named in section 6: durability across a crash or power loss during the commit itself,
concurrent writers, cancellation mid-batch, device behaviour, and any claim about provenance as a
shipped record, because schema V10 has no provenance record.

## 2. Acceptance criteria and the test that carries each

The test file is `Tests/AccountTests/StatementImportBatchAtomicityTests.swift`. Test names are the
evidence; the CI run that executed them on a given head is named on the pull request for that head.

| AC | Requirement (#212) | Test |
| --- | --- | --- |
| AC-1 | A successful synthetic batch persists every included movement and its provenance | `AC-1: a complete batch persists every movement, its provenance and its amendment` |
| AC-2 | An injected mid-batch failure leaves zero transactions, provenance and amendment records through a fresh context | `AC-2: an injected mid-batch failure after a movement, its amendment and its provenance leaves zero of all three` |
| AC-2 | A refused row writes nothing | `AC-2: a row the rules refuse writes nothing and names the rule it broke` |
| AC-3 | Unrelated unsaved changes are neither saved nor discarded | `AC-3: a batch refuses a context that already holds unsaved edits`, `AC-3: a batch in its own context leaves the app's unsaved edit pending, on failure and on success`, `AC-3: a rollback in a shared context would take the user's unsaved edit with it, which is why the batch needs its own` |
| AC-4 | A duplicate source-row identity causes no partial batch and no silent merge | `AC-4: two rows claiming the same source identity are refused before anything is written`, `AC-4: two rows with the same date, amount and description both survive when their source rows differ` |
| AC-5 | The proof runs on the supported iOS deployment target and the CI simulator | the file is in `Tests/AccountTests`, which `project.yml` builds for iOS 26.0 and the `build-and-test` job runs on the selected iPhone simulator |
| AC-6 | Findings document the exact APIs, limitations and recommended boundary | this document, plus the two platform tests below |

Two further tests carry the platform facts the recommendation rests on:

- `A throw inside context.transaction does not undo the inserts it already made`
- `Each existing per-row write path saves its row, so repeated single-row creates are not one commit`

## 3. The APIs, exactly

**`ModelContext.transaction { }`** runs the block and then saves the context. A throw inside the block
does not undo what the block already inserted or mutated on this platform. That is not this spike's
discovery: `Sources/Account/TransactionAmendments.swift` says so above the amendment write ("a throw
inside `context.transaction` does not roll back on this platform"), `CommitmentManagement`,
`AccountHistoryStore` and `MonthlyReviewManagement` record the same observation at their own write
paths, and `MonthlyAccountStoreTests` AC-023 locks the replacement mechanism in place. The consequence for an import is direct: a batch that inserts rows inside one
`context.transaction` and then throws has already lost control of them.

**`ModelContext.rollback()`** discards every unsaved change in that context. It is context-wide: it
does not know which changes the batch made. This is why a batch may not share a context with the
user's in-progress edits, and why the refusal in `StatementBatchProbe.write` comes before the first
mutation rather than after it.

**`ModelContext.save()`** is the commit point. The proof reads results back through a **fresh
`ModelContext`** on the same container, because the writing context's own view of its changes is not
evidence of what was stored.

**`ModelConfiguration(isStoredInMemoryOnly: true)`** with
`Schema(versionedSchema: AccountCurrentSchema.self)` and `AccountMigrationPlan.self` is the container
the proof uses, matching the pattern the rest of the suite uses. No frozen schema snapshot was
touched and no migration stage was added.

**Provenance has no record.** `TransactionRecord` carries no statement, batch, source-row or
parser-version field, and schema V10 has no import record. #211's audit asks for a separate record
keyed to the created movement rather than fields added to a frozen version, and that is the right
call, but it is a schema change: a version 11 with the record set extended, a frozen V10 hash test and
a migration stage. This spike therefore registers one probe model, `ImportBatchProvenanceProbe`, in a
container built from `AccountSchemaV10.models` plus that probe, and proves the boundary holds with a
third record type in the same transaction. It does not prove a shipped provenance record, because
there is not one.

## 4. Findings

**Finding 1: the batch needs its own context, and that is a requirement, not a preference.** Three
tests carry it. A batch run in a context holding the user's unsaved rename refuses to start and leaves
the edit pending and unsaved. The same batch in its own context fails, then succeeds, and in both
cases the app's edit is still pending and a fresh context still reads the stored name. And the
counter-case is in the suite on purpose: the same batch in the shared context rolls the context back
on failure and the user's rename is gone. Any design that writes imports through the app's main
context will eventually delete an edit the user made.

**Finding 2: a batch cannot be built from the existing per-row write paths.**
`TransactionManagement.create`, `TransactionManagement.recordTransfer`,
`TransactionAmendmentManagement.record`, `.amend` and `.remove` each end in their own
`context.transaction`, which saves. Composed in a loop, they are a sequence of commits: the test
shows the first movement durable in another context before the second row is refused, so the
"batch" is a partial import with a clean-looking failure. #211's audit warned not to assume repeated
successful single-row creates are atomic; this is the measurement behind that warning. It also means
the spike had to replicate the record construction those paths already contain, which is a second
reason to factor it out (Finding 3).

**Finding 3: the record construction is duplicated three times already.**
`TransactionManagement.create`, `TransactionManagement.validate` plus the two amendment writers all
build a `TransactionRecord` field by field from a `ValidatedTransaction`. The spike's `plan` step is a
fourth copy. A production batch writer needs one shared builder, or the import will drift from the
register the first time a field is added.

## 5. Recommended production write boundary

1. **One context per import, owned by the importer.** Create it from the app's container, set
   `autosaveEnabled = false`, and never use the app's `mainContext`. Because rollback is
   context-wide, the batch's context must hold nothing but the batch.
2. **Refuse a dirty context before the first mutation.** `guard !context.hasChanges else { throw ... }`,
   the same rule `CommitmentManagement` and `AccountHistoryStore` already apply to their own writes.
3. **Split the write into three phases.** Refuse (identity and policy), build (validate every row and
   construct every record, where all data errors surface), insert (one `context.transaction`
   containing inserts only). Nothing that can throw on data belongs inside the insert block, because
   a throw there cannot be undone by the platform.
4. **Roll back before rethrowing.** `catch { context.rollback(); throw error }` around the insert
   block. The platform does not do this for the caller.
5. **Verify through a fresh context** in tests, and treat the writing context's state as an
   implementation detail.
6. **Write provenance in the same transaction as the movements it describes**, keyed to the movement
   id and carrying the source row identity. Identity is the source row, never the row's values.
7. **Delete the source statement only after the commit returns**, never before, and treat a failed
   deletion as a recoverable state rather than as an import failure. The exact ordering is #214's
   contract, not this proof's.
8. **Do not compose the batch from the per-row management APIs.** Either add internal insert-only
   variants the batch can call inside its own transaction, or move the record construction into one
   shared builder the batch uses.

## 6. What this leaves open

- **Durability of the commit itself.** An in-memory store proves the context boundary, not the disk.
  A crash, a power loss or a full volume between `save()` and the source-file deletion is not covered,
  and `ModelContext.save()` returning without throwing is not evidence that the bytes reached stable
  storage. This needs a device or a file-backed store run before the boundary is called durable.
- **Concurrency.** The proof runs one writer on the main actor. Two importers, an import during a
  rollover, and an import while the walkthrough holds its own pending answers are all untested.
- **Cancellation mid-batch.** The proof injects a failure; it does not exercise `Task` cancellation
  between rows, which would leave the same residue if the cancellation path skipped the rollback.
- **Provenance as a shipped record.** The probe is not a schema. The version 11 record set, its frozen
  V10 hash test and its migration stage are Stage 1 work.
- **The amendment path is replicated, not called.** `TransactionAmendmentManagement.record` saves, so
  the spike builds the movement and its audit row itself, using the same validation
  (`allowsCompletedPeriod: true`) and the same snapshot encoding. If the amendment rules change, the
  import will not inherit the change until Finding 3 is fixed.
- **No performance or size evidence.** Batch size, memory and the time one transaction takes on a real
  statement are unmeasured, so this says nothing about #214's file, row and batch limits.
- **Simulator only.** Every result is from the CI iPhone simulator on the deployment target the project
  builds. No device has run this.
- **No UI, no parser, no file access.** The batch receives already-parsed rows. Picker access,
  security-scoped URLs, encoding and malformed rows belong to #213 and #214.

## 7. What Stage 1 needs before a real write boundary exists

1. Schema version 11 with the import batch and provenance records, a frozen V10 hash test and a
   lightweight migration stage, reviewed against the schema version policy.
2. One shared `TransactionRecord` builder used by the register, the amendment path and the import.
3. Insert-only write variants (or a batch writer in `Sources`) that do not save per row.
4. A file-backed run of the same proof, on a device, before the boundary is described as durable.
5. The AC statuses in #211 updated to point at these tests, and this document's open items assigned.
