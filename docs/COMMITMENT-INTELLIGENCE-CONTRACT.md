# Commitment Intelligence — Stage 0 domain and technical contract

Status: Stage 0 contract, 18 December 2026; re-cut onto `main` at `59731a18ec971729f0c40de539ebce697b475dc3` on 20 December 2026, with the referenced symbols re-checked at that commit.
Parent: [#271](https://github.com/melusi-k/account/issues/271)
Related: [statement import #210](https://github.com/melusi-k/account/issues/210), [transaction register #82](https://github.com/melusi-k/account/issues/82), [reconciliation #83](https://github.com/melusi-k/account/issues/83), [financial accounts #94](https://github.com/melusi-k/account/issues/94), [Category Intelligence #257](https://github.com/melusi-k/account/issues/257).

This document closes the Stage 0 design questions for Commitment Intelligence. It is a contract for subsequent implementation, not evidence that the records, services, screens or tests described here already exist.

## 1. Repository baseline verified

The review was performed against the repository default branch on 18 December 2026. The following are present in the current codebase:

| Area | Existing implementation | Consequence for this feature |
| --- | --- | --- |
| Commitments | `CommitmentRecord` in `Sources/Account/AccountModels.swift`; `CommitmentManagement`; `CommitmentSchedule` bridge | Reuse the current commitment identity, recurrence anchor, activation date, effective end date and dated pause history. Do not create a parallel commitment store or a second recurrence engine. |
| Occurrence eligibility and capture | `MonthlyAccountStore.eligibleSet` delegates to `MonthlyAccountEngine.eligibleOccurrences`; `CommitmentOccurrenceLedger` derives per-date paid/partial/skipped state; `CommitmentManagement.recordOccurrencePayment` records ordinary linked expenses | Reuse this schedule and ledger. The current ledger assigns commitment-linked payments oldest-first from aggregate period payments; it is not a durable, user-selected transaction-to-occurrence allocation. |
| Monthly answers/history | `WorkingAccountEntryRecord`, `CompletedAccountSnapshotRecord`, `CompletedAccountEntrySnapshotRecord`, amendment/version chain | Payment reconciliation must remain separate from kept / partly kept / not kept answers. Completed snapshots are immutable; historical changes use the existing amendment/version flow. |
| Actual movements | `TransactionRecord` in `Sources/Account/IncomeModels.swift` | This remains the single source of truth for actual money movements. Amounts are positive canonical decimal strings with explicit currency and kind; the date determines the stored accounting period. |
| Transaction writes | `TransactionManagement.validate`, `create`, amendment operations and `recordTransfer` | Reuse the validated transaction boundary. Do not write around it or mutate a source transaction to represent an allocation. |
| Existing payment link | `TransactionRecord.linkedCommitmentID` | This is a commitment-level legacy link, not an occurrence allocation. It cannot identify which weekly/fortnightly occurrence a payment settles. |
| Existing reconciliation | `CommitmentPayments` and `CommitmentReconciliationEngine` in `Sources/Account/CommitmentReconciliation.swift` | Already handles multiple linked expenses, partial settlement, overpayment, refunds and transfer exclusion at commitment/period level. It does not persist allocations or assign a payment to a particular occurrence. |
| Categories | Commitment `CategoryRecord` and financial transaction `FinancialCategoryRecord` are separate records | Discovery may suggest labels/categories, but must resolve to the correct existing domain type and cannot conflate the two. |
| Schema | `AccountCurrentSchema` is V11; older versions are frozen copies | New persistent records require V12 as an additive schema version and migration. Freeze V11 exactly as shipped; never edit a frozen schema definition or add fields to `TransactionRecord` as a shortcut. |
| Statement import | CSV mapping/preview and `CSVAtomicImportWriter` exist; PDF/OCR and full production flow have separate evidence gaps | Import discovery must run only after the confirmed import batch has durably committed and been verified. No discovery may make a failed import appear successful. |
| Archive/restore | Existing archive format and restore paths cover current model sets | Every new persistent record must be included in archive export, validation, merge/replace restore and round-trip tests. |

### Important existing limitations

1. `linkedCommitmentID` is not a transaction-allocation table. It supports commitment-level payment reconciliation only.
2. Existing reconciliation groups linked expenses by accounting period and commitment. `CommitmentOccurrenceLedger` then derives which scheduled occurrence those payments settle, oldest-first, including partial settlement. This is occurrence-aware derived allocation, but it is not persisted as a transaction-to-occurrence link and the user cannot explicitly choose a different occurrence.
3. Existing reconciliation explicitly reports a payment in a different currency as unreconciled; it does not convert it. The new feature must not quietly introduce a different currency rule.
4. Existing transfer records are linked debit/credit pairs and are excluded from income/expense and commitment payments.
5. Existing monthly accounting answers are user-entered and are not inferred from payment state. This separation is mandatory.
6. The current commitment amount is a single optional amount on the commitment record. There is no explicit fixed-versus-variable measurement mode or persisted target/actual occurrence model. The current occurrence ledger is derived from linked payments; it does not persist per-occurrence allocations.
7. Existing transaction creation and import paths do not yet share a commitment-discovery event boundary or persistent suggestion inbox.

## 2. Domain language and ownership

The feature has four distinct concepts:

- **Transaction:** an actual movement of money. The existing `TransactionRecord` is authoritative and is never copied to create a commitment payment.
- **Commitment:** the user's stated obligation or spending intention, with a confirmed lifecycle and recurrence definition.
- **Occurrence:** one scheduled instance of a commitment, identified by its commitment and scheduled due date. An occurrence belongs to the accounting period containing that due date.
- **Allocation:** an explicit, auditable association of some or all of one existing expense transaction to one commitment occurrence. An allocation is not a transaction and does not change the source transaction.

A fifth concept supports discovery:

- **Suggestion:** a persisted, reviewable hypothesis that a set of transaction patterns may represent a commitment. It is evidence, not a commitment and not an accounting answer.

The relationship is:

```
Commitment 1 ── * Occurrence 1 ── * Allocation * ── 1 Transaction
                         Suggestion ──(confirmed by user)──> Commitment
```

The source transaction remains the only record counted in transaction totals, category actuals, account balances and spending reports. Allocations are read only for commitment reconciliation.

## 3. Commitment and occurrence semantics

### 3.1 Commitment modes

The existing lifecycle kind remains once-off or recurring. Add a separate measurement mode for recurring commitments:

| Mode | Expected value | Actual value | Examples |
| --- | --- | --- | --- |
| Fixed recurring | Required amount per scheduled occurrence | Sum of allocations, net of applicable refunds | Bond repayment, vehicle finance, fixed insurance debit |
| Variable recurring | Optional target per scheduled occurrence | Sum of allocations, net of applicable refunds | Groceries, electricity, household expenses |
| Once-off | Existing optional expected amount for the single due occurrence | Sum of allocations, net of applicable refunds | A single planned purchase or bill |

A variable target is a planning reference, not a contract, a hard cap or an exact-match requirement. A variable occurrence remains valid when its target is absent. Its actual is still derived from allocations. A target variance is factual and must not be presented as a judgement.

For a monthly groceries commitment, the monthly recurrence produces one monthly occurrence. Several grocery transactions can contribute to that occurrence. For a weekly variable commitment, each scheduled week is its own occurrence; the monthly account may still show one answer for the commitment across all eligible weekly occurrences, as it does today.

The measurement mode must be explicit and persisted. It must not be guessed from amount variance or category. Existing commitments migrate as fixed when they have a valid amount; amount-less commitments retain an explicit unresolved/legacy state until safely classified rather than being silently assigned a target of zero.

### 3.2 Occurrence identity and generation

- An occurrence represents one scheduled date, not one transaction and not one monthly-account answer.
- Its stable natural identity is the commitment ID plus scheduled due date. The occurrence remains derived from the existing schedule engine; do not persist a duplicate occurrence row unless a later requirement proves that a durable row is necessary. Allocation records store the commitment ID and scheduled due date as the occurrence reference.
- Generate eligible dates through the existing `CommitmentManagement.scheduleValue` and `MonthlyAccountEngine` logic. Do not reimplement recurrence, activation, end-date or pause calculations.
- The accounting period is derived from the scheduled due date using the user's existing accounting calendar. It is not derived from the payment date.
- The occurrence stores the schedule/measurement facts needed to reproduce what was expected at the time, including the due date, period boundaries, mode, optional target/fixed amount and currency. Changes to a commitment must not rewrite completed historical expectations.
- The existing `CommitmentOccurrenceLedger` already derives scheduled occurrence states from the canonical schedule and commitment-linked payments, including FIFO settlement, partial payment and skipped dates. Extend this as the legacy/default derived view; explicit allocation records become the authoritative occurrence assignment where present.
- Occurrence state is derived from eligibility, target/expected amount, allocations and refunds. Do not persist a mutable status that can drift from those facts.
- A recurring commitment can have multiple occurrences in one accounting period. The monthly-account answer remains one answer per commitment per period; occurrence reconciliation is a separate, more detailed view.

### 3.3 Allocation rules

Stage 1 explicit allocation semantics (complementing the existing derived FIFO ledger):

1. One occurrence can receive zero, one or many allocations.
2. One transaction can be allocated to at most one occurrence in the first release. A transaction may be partially allocated; the remaining amount stays visibly unallocated. Splitting one transaction across several occurrences is deferred until a separately tested design justifies it.
3. Allocated amount is positive, decimal-safe and in the transaction's original currency. It cannot exceed the source transaction's remaining unallocated amount.
4. The sum of allocations for a transaction can never exceed its original amount. Repeated requests must be idempotent or refused; duplicate allocation IDs and duplicate source/occurrence links must not double count. The existing FIFO ledger remains the fallback for legacy commitment-linked transactions with no explicit allocation; when an explicit allocation exists for a transaction, the reconciliation reader must suppress that transaction's legacy FIFO contribution.
5. Allocations are only for eligible expense transactions. Income and transfers cannot fulfil an expense commitment. A refund is not a new allocation; it offsets the expense it references and reduces the net amount that expense contributes to its allocation.
6. A transaction and occurrence must use the same currency for a counted allocation in the initial release. A different-currency transaction remains visible as unresolved/unallocated with a reason. Reconciliation #83 explicitly does not convert a manually recorded payment; this feature must not invent a rate or silently diverge from that rule. Any future conversion must use the already-approved conversion service and store its rate/timestamp/evidence.
7. A payment may settle an occurrence even if its transaction date differs from the due date, but the allocation must identify the occurrence explicitly and show both dates. A late payment does not silently move the occurrence to the payment's accounting period.
8. Allocation creation, change and removal are explicit user actions. Each change records provenance/time and, for historical periods, the required amendment reason/audit.
9. A missing transaction, no allocation, or no detected pattern is not proof that an occurrence was missed. Existing monthly-account answers remain untouched.

The initial one-transaction-to-one-occurrence rule keeps allocation arithmetic and source transaction availability deterministic while satisfying the approved requirement for many transactions to contribute to one occurrence. Cross-occurrence splitting is intentionally not smuggled into the first implementation.

### 3.4 Reconciliation values

For an occurrence:

- **Fixed expected:** fixed amount per occurrence.
- **Variable target:** optional target amount per occurrence.
- **Actual allocated:** sum of valid allocations, net of refunds against those source expenses, in the occurrence currency.
- **Remaining fixed amount:** max(expected − actual, 0), when expected is known.
- **Target variance:** actual − target, when a variable target exists.
- **Overpaid/over-target:** shown separately; never represented as negative outstanding.
- **Unresolved:** allocations or candidate payments that cannot be counted, with a reason.

No amount/target means unavailable, not zero. Multiple occurrence totals may be rolled up to the accounting period, but the detail must remain traceable to individual occurrences and source transactions. No amount may be counted a second time in category actuals, account balances, budgets or spending totals.

## 4. Legacy commitment links and migration compatibility

Existing `TransactionRecord.linkedCommitmentID` data is live production history. It must not be discarded, overwritten or counted twice.

Stage 0 selects the **legacy-link adapter**; no automatic backfill is required for the first release:

- Existing `linkedCommitmentID` transactions continue to feed the existing `CommitmentOccurrenceLedger` FIFO derivation.
- New explicit allocations reference the source transaction and occurrence without changing `TransactionRecord`.
- If a transaction has one or more explicit allocations, those allocations are authoritative for that transaction and its legacy FIFO contribution is suppressed. A transaction must never appear in both paths.
- Existing transactions without explicit allocations retain their current behaviour and history. The migration does not invent a historical occurrence assignment.
- If an existing linked transaction is later explicitly reassigned, that action creates the allocation/audit record and removes it from the legacy fallback by the same atomic write boundary.

This adapter is preferred over bulk backfill because the existing payment link names only a commitment; the current ledger's FIFO rule is derived, not a stored user choice. A migration cannot claim that a historical transaction was explicitly assigned to a particular occurrence. Ambiguous links remain on the legacy path until the user chooses to reassign them. A schema migration must preserve all existing V11 rows, links, completed snapshots, amendments and archive restore compatibility.

## 5. Discovery and suggestion lifecycle

### 5.1 Shared triggers

One domain discovery service consumes eligible transaction-created events from:

- a successful, verified statement-import batch; and
- eligible new transactions recorded through supported in-app transaction flows.

The same normalisation, evidence rules and deduplication apply regardless of entry path. The import path invokes discovery only after the atomic writer has verified durable success. A discovery failure must not roll back or misreport an already committed import; it must leave a retryable discovery state.

The first release does not include bank-feed connectivity. Transaction edits, refunds and reversals must invalidate or refresh affected evidence without creating duplicate suggestions.

### 5.2 Eligible evidence

- Expense transactions are primary evidence for outgoing commitments.
- Refunds and reversals adjust evidence for their referenced expense; they are not independent recurring-payment evidence.
- Transfers are excluded by default because they are movements between the user's own accounts, not household spending.
- Income is outside outgoing commitment discovery.
- Descriptions, merchant text, category, amount, dates, account and recurrence intervals are evidence inputs, not proof.
- Category Intelligence may contribute category/description context. Its category suggestion, acceptance or learning event cannot create, edit, end or link a commitment.

Discovery must support fixed recurring patterns and aggregate variable spending patterns. It must explain the observed dates, frequency, amount range/consistency, category/account context and confidence in plain language. It must not create a commitment merely because a description repeats.

### 5.3 Persisted suggestion lifecycle

A suggestion record must carry a stable identity/deduplication key, candidate type, evidence transaction IDs, evidence summary, confidence/rationale, proposed commitment fields, proposed historical start/anchor, status, created/updated timestamps and dismissal/reconsideration metadata.

Lifecycle:

- `pendingReview`: visible in the review inbox; no commitment or allocation is created.
- `confirmed`: the user confirmed a specific action. Store the resulting commitment/allocation references for traceability.
- `dismissed`: the user rejected this candidate. Suppress the same evidence/pattern from immediately reappearing.
- `superseded`: newer evidence materially changes the candidate; retain history and point to the replacement suggestion.

A materially new transaction can reopen/reconsider a dismissed pattern under a documented threshold; routine reprocessing of the same evidence cannot. Re-running import discovery and ongoing discovery over the same transactions must resolve to the same suggestion, not duplicates.

Confirmation is granular: the user can create a commitment, match an existing commitment, edit proposed details, select the historical start date/anchor and select which transactions to allocate. No suggestion action can silently create, change, end or link a commitment.

## 6. Historical reconstruction and accounting boundaries

- Imported history is evidence of observed activity, not proof of the commitment's true beginning. Show a proposed start date/anchor and the evidence window; require the user to confirm or correct it.
- The first observed transaction is never automatically treated as the true activation date.
- Once confirmed, generate the historical schedule using the existing recurrence engine and dated pause/end rules. Do not infer pause intervals or an end date from a gap in transactions.
- Historical transaction links/allocations require explicit confirmation. Do not bulk-link solely because amounts or descriptions match.
- For an already completed accounting period, a new or changed allocation must use the existing amendment/version process and reason. The completed snapshot is immutable; an amendment creates a new version rather than rewriting the prior snapshot.
- For an open period, reconcile allocations without changing the user's kept / partly kept / not kept answer. Payment progress and the monthly-account answer are separate facts.
- Missing transactions, unlinked transactions and absent evidence never automatically mark an occurrence or monthly account as missed/not kept.

## 7. Persistence, schema, archive and privacy

### 7.1 Proposed record boundaries

Exact SwiftData class names are implementation details, but the minimum durable concepts are:

- allocation record: stable ID, transaction ID, commitment ID plus scheduled due date (the deterministic occurrence reference), allocated canonical amount/currency, provenance/source, created/updated timestamps and audit linkage;
- suggestion record: stable deduplication identity, candidate/proposal data, evidence references, confidence/rationale, lifecycle status, dismissal/reconsideration state and timestamps.

Do not add import-specific or allocation fields to the frozen `TransactionRecord` schema. Prefer separate records referencing its UUID.

### 7.2 Schema and archive

- Current schema is V11. Adding allocation/suggestion records and explicit commitment measurement/target fields requires V12: freeze V11 exactly as shipped, add an additive migration stage and update schema expectations/hash tests.
- Do not edit any frozen schema copy. Follow `docs/SCHEMA-VERSION-POLICY.md`.
- Add every durable record to the archive format, validation, merge/replace semantics and restore path. The current archive baseline is v9; the expected additive archive version for V12 records is v10, subject to the archive-format policy and exact implementation review. Preserve referential integrity, legacy links, occurrence history, allocation audit and suggestion status.
- Prove file-backed V11-to-V12 migration with existing transaction/commitment/snapshot data, and prove archive v9-to-v10 export → restore/merge/replace round trips. A successful in-memory migration alone is not sufficient evidence of file-backed restore.
- Store monetary values as canonical decimal strings and explicit ISO currency codes. Do not use binary floating point for money.
- Store dates as local civil ISO dates, not timestamps used as recurrence dates.

### 7.3 Privacy

- Discovery and pattern analysis run on-device.
- Transaction descriptions, merchant names, amounts, account names/identifiers, evidence IDs, source locators and suggestion evidence must not be sent to analytics, diagnostics or external services.
- Tests and repository fixtures use synthetic data only. Never commit the supplied real statement or real/derived personal transaction information.
- Logs may report counts and non-sensitive error codes only; no raw financial evidence, hashes or descriptions.

## 8. Failure, concurrency and consistency

- Allocation writes must validate against a fresh store read and commit atomically in a context owned by the operation. Do not share a rollback-capable context with unrelated unsaved UI edits.
- Revalidate the transaction's remaining unallocated amount inside the write boundary to prevent two concurrent allocations from overspending the same transaction.
- A failed allocation must leave no allocation or audit row. A post-write verification failure must be reported as unverified, not as a safe-to-retry failure.
- Suggestion confirmation that creates a commitment and its initial allocations must be atomic, or use a durable explicit intermediate state that can recover without duplicate commitments/allocations.
- Deleting/archiving a commitment or transaction must preserve allocation/audit integrity. Existing deletion guards and transaction amendment rules remain authoritative.
- Reprocessing the same import receipt or transaction-created event is idempotent.
- Reconciliation is derived from transactions, refunds, occurrences and allocations; no stored aggregate is authoritative.

## 9. Acceptance criteria → named test contract

The following names are required test targets, not claims that these tests already exist. Tests belong to the stage that implements the behaviour.

| Contract | Required test targets |
| --- | --- |
| Occurrence generation uses the canonical schedule | `CommitmentOccurrenceGenerationTests.generatesStableOccurrencesFromConfirmedSchedule`; `...respectsActivationDateAndFirstDueAnchor`; `...respectsEffectiveEndDateAndDatedPauseHistory`; `...usesExistingAccountingCalendarForOccurrencePeriod`; `...usesCommitmentAndDueDateAsStableOccurrenceIdentity` |
| Fixed, variable and once-off semantics | `CommitmentMeasurementTests.fixedOccurrenceRequiresExpectedAmount`; `...variableOccurrenceAllowsMissingTarget`; `...variableActualIsDerivedFromAllocations`; `...targetVarianceDoesNotRequireExactMatch`; `...onceOffRetainsSingleDueOccurrenceSemantics` |
| Many transactions to one occurrence | `CommitmentAllocationTests.aggregatesMultipleTransactionsIntoOneOccurrence`; `...supportsPartialAllocationAndVisibleUnallocatedRemainder`; `...preventsOverAllocationAndDuplicateLinks`; `...doesNotChangeSourceTransaction`; `...refusesSecondOccurrenceForSameTransactionInInitialRelease` |
| Transaction eligibility and money integrity | `...refusesIncomeAndTransferAllocations`; `...refundReducesTheReferencedExpenseAllocation`; `...foreignCurrencyRemainsUnresolvedWithoutInventedRate`; `...usesDecimalSafeArithmetic` |
| Legacy link compatibility | `CommitmentLegacyLinkMigrationTests.preservesExistingLinkedCommitmentPayments`; `...doesNotCountLegacyLinkAndAllocationTwice`; `...leavesAmbiguousLegacyLinksForReview` |
| Discovery triggers and deduplication | `CommitmentDiscoveryTests.runsAfterVerifiedImportCommit`; `...runsForEligibleInAppTransactionCreation`; `...reprocessingSameEvidenceDoesNotDuplicateSuggestion`; `...refundAndEditRefreshAffectedEvidence`; `...excludesTransfersAndIncome` |
| Suggestion control and historical evidence | `CommitmentSuggestionTests.requiresConfirmationBeforeCreatingOrLinking`; `...dismissalSuppressesUnchangedEvidence`; `...materialNewEvidenceCanReconsiderDismissedCandidate`; `...explainsEvidenceAndConfidence`; `...historicalStartIsProposedButNeverAssumed`; `...userCanCorrectProposedStartAndAnchor` |
| Accounting and snapshot integrity | `CommitmentOccurrenceReconciliationTests.paymentDoesNotChangeMonthlyAccountAnswer`; `...missingPaymentDoesNotMarkOccurrenceMissed`; `...latePaymentSettlesExplicitOccurrenceWithoutMovingItsPeriod`; `...completedPeriodAllocationRequiresAmendment`; `...amendmentPreservesPriorSnapshotVersion` |
| Schema, archive and privacy | `CommitmentIntelligenceMigrationTests.migratesV11StoreWithoutLosingExistingHistory`; `...roundTripsOccurrenceAllocationAndSuggestionRecords`; `...mergeAndReplacePreserveReferentialIntegrity`; `CommitmentIntelligencePrivacyTests.noFinancialEvidenceInLogsOrAnalytics` |

### Existing regression suites to keep green

- `MonthlyAccountEngineTests`, `MonthlyAccountStoreTests`, `CommitmentManagementTests` and the Phase 1 acceptance suites.
- `CommitmentReconciliationTests`, including partial payments, weekly period totals, refunds, overpayments, late-period links, transfers and foreign-currency unresolved behaviour.
- `TransactionManagementTests`, `TransactionAmendmentTests`, `TransactionArchiveTests`, `ArchiveRestoreTests` and schema migration/hash tests.
- Statement import mapping, preview, atomic writer, privacy and completed-period amendment suites.
- Category Intelligence suites, proving category learning remains separate from commitment confirmation.

## 10. Stage boundaries and exit gates

### Stage 0 acceptance criteria

- **AC-0.1 — Domain contract:** Commitment, occurrence, transaction, allocation and suggestion responsibilities are distinct, and fixed, variable and once-off measurement semantics are explicit.
- **AC-0.2 — Compatibility:** The contract reuses the existing recurrence/occurrence ledger and canonical transaction path, preserves legacy commitment links without double counting, and protects completed accounting history.
- **AC-0.3 — Safety and persistence:** Allocation, discovery, privacy, migration, archive/restore, atomicity and failure boundaries are specified without changing production data or schema in Stage 0.
- **AC-0.4 — Delivery evidence:** Stages 1–5 have named test targets, regression suites and explicit exit evidence; planned tests are not represented as already passing. The Stage 0 PR description must reference parent issue #271 and identify AC-0.1 through AC-0.4 so repository review automation can verify traceability.

| Stage | Scope | Exit evidence |
| --- | --- | --- |
| 0 — Contracts (this document) | Domain boundaries, approved semantics, compatibility, privacy, migration plan and named test mapping | Owner-reviewed contract; issue #271 updated; no unresolved product blocker hidden as an implementation assumption |
| 1 — Occurrence/allocation foundation | Versioned records, occurrence generation, atomic allocation writes, legacy compatibility | V11-to-V12 migration and archive evidence; file-backed persistence tests; all occurrence/allocation tests; regression suites green |
| 2 — Import-time discovery | Run shared discovery after verified statement import; historical candidate evidence and confirmation | Synthetic import-to-suggestion integration tests; import failure does not trigger/claim discovery; no real financial fixtures |
| 3 — Ongoing discovery and inbox | Eligible in-app transaction event integration, suggestion persistence, review/confirm/dismiss/reconsider | Trigger parity, dedupe, lifecycle and UI interaction tests |
| 4 — Reconciliation and accounting | Per-occurrence allocation totals, variable target/actual, refunds, late payments and historical amendments | Calculation matrix, no-double-count tests, completed snapshot/version evidence |
| 5 — Hardening | Migration/restore, concurrency, performance, accessibility, privacy and release evidence | File-backed migration/restore, race/failure tests, privacy review and full CI evidence |

## 11. Explicit non-goals

- Bank-feed connectivity, credentials or external account aggregation.
- Automatic commitment creation, automatic allocation or automatic monthly-account answers.
- Cross-occurrence splitting of one transaction in the first release.
- Currency conversion for commitment allocations in the first release; foreign-currency cases remain explicit unresolved items under FIN-08 until a separately approved evidence-backed rule exists.
- Replacing the existing monthly-account answer model or creating a second transaction ledger.
- Cross-user or cloud-based learning.
- Financial advice, spending judgement or product recommendations.

## 12. Stage 0 conclusion

The product decisions needed to begin Stage 1 are now explicit. The architecture has a clear reuse path for commitments, recurrence eligibility, the existing derived FIFO occurrence ledger, transactions, amendments and archive infrastructure. A separate persisted occurrence table is not justified at this stage: occurrence identity is deterministic from commitment ID plus scheduled due date, and the durable allocation records can reference that key. The main implementation risks are the V11 freeze, V12 additive migration and archive v9-to-v10 work, safe coexistence with legacy FIFO links, atomic allocation writes, and a shared post-commit discovery boundary.

Stage 0 is complete as a domain/technical contract. No production source, SwiftData schema, transaction data or UI was changed by this stage. The named tests above are implementation requirements and must not be represented as passing until they exist and run. Stage 1 is the next authorised implementation stage under #271.
