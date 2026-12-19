import Foundation
import SwiftData
import Testing
@testable import Account

// #212 (Statement import Stage 0, parent #210, stage contract #211): the feasibility proof that a
// statement-shaped batch can be written all-or-nothing on the supported deployment target, without
// disturbing unrelated pending edits.
//
// Everything here is synthetic and in memory. There is no production import path and no schema
// change: the writer under test is this file's own spike harness, and every record it writes is one
// the app ships today (AccountCurrentSchema, schema V10). The import provenance record a real
// importer will need does not exist yet, so the tests that cover provenance register one probe model
// in a container built from the production models plus that probe. The findings, and what they leave
// open, are in docs/STATEMENT-IMPORT-BATCH-ATOMICITY.md.

// MARK: - Provenance probe

/// Stands in for the import provenance record #211 asks for and schema V10 does not have. A real one
/// needs a version 11 schema, a frozen V10 hash test and a migration stage, which is out of scope for
/// this spike and must not be smuggled in through a test.
@Model
final class ImportBatchProvenanceProbe {
    @Attribute(.unique) var id: UUID
    var batchID: UUID
    var transactionID: UUID
    /// The stable identity of the statement row this movement came from. Never the row's values: two
    /// legitimate rows can share a date, an amount and a description.
    var sourceRowID: String
    var parserVersion: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        batchID: UUID,
        transactionID: UUID,
        sourceRowID: String,
        parserVersion: String = "spike-1",
        createdAt: Date = .now
    ) {
        self.id = id
        self.batchID = batchID
        self.transactionID = transactionID
        self.sourceRowID = sourceRowID
        self.parserVersion = parserVersion
        self.createdAt = createdAt
    }
}

// MARK: - What a parser hands over

/// One statement row as a parser would hand it over: the values it read, and the identity that
/// recognises the same row on a later import.
struct StatementRowProbe: Equatable, Sendable {
    var sourceRowID: String
    var dateISO: String
    var amountCanonical: String
    var descriptionText: String
    var currencyCode: String = "ZAR"
    var kind: TransactionKind = .expense
}

enum StatementBatchProbeError: Error, Equatable {
    /// The context already holds changes the user has not saved. A batch must not start there: a
    /// rollback is context-wide and would take those changes with it.
    case unsavedChangesMustBeSaved
    /// Two rows in one batch claim the same source identity. Refused before anything is written,
    /// because silently merging them would lose a movement.
    case duplicateSourceRow(sourceRowID: String)
    /// The injected failure: thrown after the named row's records are inserted, to prove the boundary
    /// undoes work it has already done.
    case injectedFailure(afterSourceRowID: String)
}

// MARK: - The batch under test

/// The spike's batch writer. Deliberately not in Sources: #212 forbids building the production write
/// path, so this exists to answer the boundary question and nothing else.
@MainActor
enum StatementBatchProbe {
    struct Written: Equatable {
        var transactionIDs: [UUID] = []
        var amendmentIDs: [UUID] = []
        var provenanceIDs: [UUID] = []
    }

    private struct PlannedRow {
        var row: StatementRowProbe
        var record: TransactionRecord
        var amendment: TransactionAmendmentRecord?
    }

    /// Writes a statement-shaped batch as one unit.
    ///
    /// Three phases, and the order is the finding:
    /// 1. Refuse. A context holding the user's unsaved edits is refused, and a batch naming the same
    ///    source row twice is refused, before the first mutation.
    /// 2. Build. Every row is validated and every record is constructed. Anything that can throw on
    ///    data throws here, where nothing has been written yet.
    /// 3. Insert. One `context.transaction`, inserts only, and the save that closes it.
    ///
    /// `recordsProvenance` selects whether the batch also writes the provenance probe, so the same
    /// writer runs against the production schema alone and against the production schema plus the
    /// probe.
    @discardableResult
    static func write(
        _ rows: [StatementRowProbe],
        categoryID: UUID,
        accountingDay: Int,
        reason: String = "Statement import row",
        in context: ModelContext,
        batchID: UUID = UUID(),
        recordsProvenance: Bool = false,
        failAfterSourceRowID: String? = nil,
        now: Date = .now
    ) throws -> Written {
        guard !context.hasChanges else {
            throw StatementBatchProbeError.unsavedChangesMustBeSaved
        }
        let validatedReason = try TransactionAmendmentRules.validatedReason(reason)

        // Phase 1: identity, refused before anything is written.
        var seen = Set<String>()
        for row in rows {
            guard seen.insert(row.sourceRowID).inserted else {
                throw StatementBatchProbeError.duplicateSourceRow(sourceRowID: row.sourceRowID)
            }
        }

        // Phase 2: every row validated and every record built, still with nothing written.
        var planned: [PlannedRow] = []
        planned.reserveCapacity(rows.count)
        for row in rows {
            planned.append(try plan(
                row,
                categoryID: categoryID,
                accountingDay: accountingDay,
                reason: validatedReason,
                in: context,
                now: now
            ))
        }

        // Phase 3: one store transaction. Only inserts happen inside it, so the only way out of it is
        // the injected failure, which is the case this proof exists to cover.
        var written = Written()
        do {
            try context.transaction {
                for item in planned {
                    context.insert(item.record)
                    written.transactionIDs.append(item.record.id)
                    if let amendment = item.amendment {
                        context.insert(amendment)
                        written.amendmentIDs.append(amendment.id)
                    }
                    if recordsProvenance {
                        let row = ImportBatchProvenanceProbe(
                            batchID: batchID,
                            transactionID: item.record.id,
                            sourceRowID: item.row.sourceRowID
                        )
                        context.insert(row)
                        written.provenanceIDs.append(row.id)
                    }
                    if let failAfterSourceRowID, item.row.sourceRowID == failAfterSourceRowID {
                        throw StatementBatchProbeError.injectedFailure(
                            afterSourceRowID: failAfterSourceRowID
                        )
                    }
                }
            }
        } catch {
            // A throw inside `context.transaction` does not discard the changes already made on this
            // platform (the same observation is recorded in Sources/Account/TransactionAmendments.swift
            // and locked in by MonthlyAccountStoreTests AC-023), so the boundary restores the context
            // itself before rethrowing.
            context.rollback()
            throw error
        }
        return written
    }

    /// Validates one row and builds the records it needs. A row dated inside a completed period takes
    /// the amendment path, which is the only path allowed to change history, and that path writes the
    /// movement and its audit row together.
    private static func plan(
        _ row: StatementRowProbe,
        categoryID: UUID,
        accountingDay: Int,
        reason: String,
        in context: ModelContext,
        now: Date
    ) throws -> PlannedRow {
        let date = try CivilDate(iso8601: row.dateISO)
        let period = try TransactionRules.period(containing: date, accountingDay: accountingDay)

        var draft = TransactionDraft()
        draft.kind = row.kind
        draft.amount = try DecimalAmount(value: row.amountCanonical, currencyCode: row.currencyCode)
        draft.date = date
        draft.descriptionText = row.descriptionText
        draft.categoryID = categoryID

        // `allowsCompletedPeriod` is lifted because the completed-period path is chosen below and
        // carries its own audit row; an open-period row is validated by exactly the rules
        // `TransactionManagement.create` runs.
        let validated = try TransactionManagement.validate(
            draft,
            accountingDay: accountingDay,
            allowsCompletedPeriod: true,
            in: context
        )
        let completed = try IncomeManagement.isCompleted(period, in: context)

        let id = UUID()
        let record = TransactionRecord(
            id: id,
            kindRawValue: validated.kind.rawValue,
            amountCanonical: validated.amount.canonicalValue,
            currencyCode: validated.amount.currencyCode,
            dateISO: validated.date.iso8601,
            periodStartISO: validated.period.startDate.iso8601,
            periodEndISO: validated.period.endDate.iso8601,
            accountID: validated.accountID,
            categoryID: validated.categoryID,
            linkedExpectedEventID: validated.linkedExpectedEventID,
            linkedCommitmentID: validated.linkedCommitmentID,
            linkedSavingsGoalID: validated.linkedSavingsGoalID,
            linkedTransactionID: validated.refundedTransactionID,
            descriptionText: validated.descriptionText,
            note: validated.note,
            createdAt: now,
            updatedAt: now
        )

        var amendment: TransactionAmendmentRecord?
        if completed {
            let afterJSON = try TransactionSnapshot.jsonString(
                TransactionSnapshot(validated: validated, id: id)
            )
            amendment = TransactionAmendmentRecord(
                transactionID: id,
                periodStartISO: validated.period.startDate.iso8601,
                periodEndISO: validated.period.endDate.iso8601,
                kindRawValue: TransactionAmendmentKind.created.rawValue,
                reason: reason,
                occurredAt: now,
                beforeJSON: nil,
                afterJSON: afterJSON,
                changedFieldsJSON: nil
            )
        }
        return PlannedRow(row: row, record: record, amendment: amendment)
    }
}

// MARK: - The proof

@MainActor
struct StatementImportBatchAtomicityTests {
    // MARK: Fixtures

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    /// The production models plus the provenance probe. In memory, so no migration stage is needed:
    /// the probe is not part of any shipped schema and never will be.
    private func makeProbeContainer() throws -> ModelContainer {
        // The current schema, not a shipped version: V10 is frozen (#281) and its models are copies,
        // so a container built from them cannot hold the live records this proof writes.
        var models: [any PersistentModel.Type] = AccountCurrentSchema.models
        models.append(ImportBatchProvenanceProbe.self)
        let container = try ModelContainer(
            for: Schema(models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    /// A context for the import, separate from the app's, with autosave off so nothing lands by
    /// accident and the only commit is the one the writer makes.
    private func makeImportContext(_ container: ModelContainer) -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private func category(_ context: ModelContext) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(
            try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context)
        )
    }

    private func draft(_ row: StatementRowProbe, categoryID: UUID) throws -> TransactionDraft {
        var draft = TransactionDraft()
        draft.kind = row.kind
        draft.amount = try DecimalAmount(value: row.amountCanonical, currencyCode: row.currencyCode)
        draft.date = try CivilDate(iso8601: row.dateISO)
        draft.descriptionText = row.descriptionText
        draft.categoryID = categoryID
        return draft
    }

    /// Completes January 2026, so a row dated inside it must take the amendment path. Completion is
    /// what makes a period history, and it is the only way to reach the amendment rules.
    private func completeJanuary(in context: ModelContext) throws -> AccountingPeriod {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(try context.fetch(FetchDescriptor<CategoryRecord>()).first)
        let period = try AccountingCalendarEngine.period(
            containing: try CivilDate(iso8601: "2026-01-15"),
            accountingDay: 1
        )
        var commitment = CommitmentDraft()
        commitment.name = "Annual insurance"
        commitment.categoryID = starter.id
        commitment.kind = .onceOff
        commitment.onceOffDueDate = period.startDate
        commitment.amountText = ""
        let validated = try #require(CommitmentDraftValidation.validated(commitment))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(
            for: account.id,
            sort: .alphabetical,
            in: context
        )
        #expect(!entries.isEmpty, "the period must have an entry, or completion proves nothing")
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context)
        #expect(try IncomeManagement.isCompleted(period, in: context))
        return period
    }

    /// Two open-period rows, one row dated inside the completed January period, and one row after it
    /// so a failure can be injected at the point where all three record types already exist.
    private func statementRows() -> [StatementRowProbe] {
        [
            StatementRowProbe(
                sourceRowID: "row-1",
                dateISO: "2026-02-03",
                amountCanonical: "412.50",
                descriptionText: "Synthetic fuel"
            ),
            StatementRowProbe(
                sourceRowID: "row-2",
                dateISO: "2026-02-04",
                amountCanonical: "180.00",
                descriptionText: "Synthetic groceries"
            ),
            StatementRowProbe(
                sourceRowID: "row-3",
                dateISO: "2026-01-20",
                amountCanonical: "75.00",
                descriptionText: "Synthetic late row"
            ),
            StatementRowProbe(
                sourceRowID: "row-4",
                dateISO: "2026-02-06",
                amountCanonical: "64.20",
                descriptionText: "Synthetic pharmacy"
            )
        ]
    }

    // MARK: AC-1: a successful batch persists every row it includes

    @Test("AC-1: a complete batch persists every movement, its provenance and its amendment")
    func aCompleteBatchPersistsEveryRowWithItsProvenanceAndAmendment() throws {
        let container = try makeProbeContainer()
        let appContext = container.mainContext
        appContext.autosaveEnabled = false
        let groceries = try category(appContext)
        let january = try completeJanuary(in: appContext)
        #expect(try IncomeManagement.isCompleted(january, in: appContext))

        let importContext = makeImportContext(container)
        let batchID = UUID()
        let rows = statementRows()
        let written = try StatementBatchProbe.write(
            rows,
            categoryID: groceries.id,
            accountingDay: 1,
            in: importContext,
            batchID: batchID,
            recordsProvenance: true
        )

        // A fresh context, because the writer's own context is not evidence of what was stored.
        let observer = ModelContext(container)
        let transactions = try observer.fetch(FetchDescriptor<TransactionRecord>())
        let provenanceRows = try observer.fetch(FetchDescriptor<ImportBatchProvenanceProbe>())
        let amendments = try observer.fetch(FetchDescriptor<TransactionAmendmentRecord>())

        #expect(transactions.count == rows.count)
        #expect(provenanceRows.count == rows.count)
        #expect(Set(transactions.map(\.id)) == Set(written.transactionIDs))
        #expect(Set(provenanceRows.map(\.transactionID)) == Set(written.transactionIDs))
        #expect(Set(provenanceRows.map(\.sourceRowID)) == Set(rows.map(\.sourceRowID)))
        #expect(Set(provenanceRows.map(\.batchID)) == Set([batchID]))

        // Exactly one row landed in history, so exactly one audit row, and it says what it created.
        #expect(amendments.count == 1)
        let amendment = try #require(amendments.first)
        #expect(amendments.map(\.id) == written.amendmentIDs)
        #expect(amendment.kind == .created)
        #expect(amendment.reason == "Statement import row")
        #expect(amendment.afterJSON != nil)
        #expect(amendment.beforeJSON == nil)
        let historical = try #require(transactions.first { $0.id == amendment.transactionID })
        #expect(historical.dateISO == "2026-01-20")
        #expect(historical.periodStartISO == "2026-01-01")

        // The open-period rows carry no audit row: they are not corrections of anything.
        for transaction in transactions where transaction.id != amendment.transactionID {
            #expect(transaction.periodStartISO == "2026-02-01")
        }
        #expect(importContext.hasChanges == false, "the batch closes its own transaction")
    }

    // MARK: AC-2: a mid-batch failure leaves nothing behind

    @Test("AC-2: an injected failure after a movement, its amendment and its provenance leaves zero of all three")
    func anInjectedMidBatchFailureLeavesNoTransactionProvenanceOrAmendment() throws {
        let container = try makeProbeContainer()
        let appContext = container.mainContext
        appContext.autosaveEnabled = false
        let groceries = try category(appContext)
        _ = try completeJanuary(in: appContext)
        let snapshotsBefore = try appContext.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count
        let workingBefore = try appContext.fetch(FetchDescriptor<WorkingAccountRecord>()).count
        #expect(snapshotsBefore == 1)

        let importContext = makeImportContext(container)
        // row-3 is the completed-period row, so by the time this throws a movement, an amendment and
        // a provenance row have all been inserted inside the batch's own transaction.
        #expect(throws: StatementBatchProbeError.injectedFailure(afterSourceRowID: "row-3")) {
            _ = try StatementBatchProbe.write(
                statementRows(),
                categoryID: groceries.id,
                accountingDay: 1,
                in: importContext,
                recordsProvenance: true,
                failAfterSourceRowID: "row-3"
            )
        }

        let observer = ModelContext(container)
        #expect(try observer.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
        #expect(try observer.fetch(FetchDescriptor<ImportBatchProvenanceProbe>()).isEmpty)
        #expect(try observer.fetch(FetchDescriptor<TransactionAmendmentRecord>()).isEmpty)

        // The history the batch touched is untouched too.
        #expect(try observer.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>()).count == snapshotsBefore)
        #expect(try observer.fetch(FetchDescriptor<WorkingAccountRecord>()).count == workingBefore)

        // And the writing context is not left holding the batch for a later save to commit.
        #expect(importContext.hasChanges == false)
    }

    @Test("AC-2: a row the rules refuse writes nothing and names the rule it broke")
    func aRefusedRowWritesNothing() throws {
        let container = try makeProbeContainer()
        let appContext = container.mainContext
        appContext.autosaveEnabled = false
        let groceries = try category(appContext)
        _ = try completeJanuary(in: appContext)

        let importContext = makeImportContext(container)
        var rows = statementRows()
        // A negative amount is refused by the same rule an open-period write runs.
        rows[1].amountCanonical = "-5.00"
        #expect(throws: TransactionError.amountNotPositive) {
            _ = try StatementBatchProbe.write(
                rows,
                categoryID: groceries.id,
                accountingDay: 1,
                in: importContext,
                recordsProvenance: true
            )
        }

        let observer = ModelContext(container)
        #expect(try observer.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
        #expect(try observer.fetch(FetchDescriptor<ImportBatchProvenanceProbe>()).isEmpty)
        #expect(try observer.fetch(FetchDescriptor<TransactionAmendmentRecord>()).isEmpty)
        #expect(importContext.hasChanges == false)
    }

    // MARK: AC-3: unrelated unsaved changes are neither saved nor discarded

    @Test("AC-3: a batch refuses a context that already holds unsaved edits")
    func aBatchRefusesAContextThatHoldsUnsavedEdits() throws {
        let container = try makeContainer()
        let appContext = container.mainContext
        appContext.autosaveEnabled = false
        let groceries = try category(appContext)
        _ = try completeJanuary(in: appContext)

        groceries.name = "Renamed by the user"
        #expect(appContext.hasChanges)

        #expect(throws: StatementBatchProbeError.unsavedChangesMustBeSaved) {
            _ = try StatementBatchProbe.write(
                statementRows(),
                categoryID: groceries.id,
                accountingDay: 1,
                in: appContext
            )
        }

        // The refusal saves nothing and discards nothing: the edit is still there, still unsaved.
        #expect(groceries.name == "Renamed by the user")
        #expect(appContext.hasChanges)
        let observer = ModelContext(container)
        let target = groceries.id
        let stored = try #require(try observer.fetch(FetchDescriptor<FinancialCategoryRecord>(
            predicate: #Predicate { $0.id == target }
        )).first)
        #expect(stored.name == "Groceries")
        #expect(try observer.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
    }

    @Test("AC-3: a batch in its own context leaves the app's unsaved edit pending, on failure and on success")
    func aBatchInItsOwnContextLeavesTheAppsUnsavedEditAlone() throws {
        let container = try makeContainer()
        let appContext = container.mainContext
        appContext.autosaveEnabled = false
        let groceries = try category(appContext)
        _ = try completeJanuary(in: appContext)

        groceries.name = "Renamed by the user"
        #expect(appContext.hasChanges)

        // Failure first.
        let failingContext = makeImportContext(container)
        #expect(throws: StatementBatchProbeError.injectedFailure(afterSourceRowID: "row-2")) {
            _ = try StatementBatchProbe.write(
                statementRows(),
                categoryID: groceries.id,
                accountingDay: 1,
                in: failingContext,
                failAfterSourceRowID: "row-2"
            )
        }
        #expect(groceries.name == "Renamed by the user")
        #expect(appContext.hasChanges)

        // Then success. The batch commits its own work and still does not commit the user's edit.
        let succeedingContext = makeImportContext(container)
        try StatementBatchProbe.write(
            statementRows(),
            categoryID: groceries.id,
            accountingDay: 1,
            in: succeedingContext
        )
        #expect(groceries.name == "Renamed by the user")
        #expect(appContext.hasChanges)

        let observer = ModelContext(container)
        let target = groceries.id
        let stored = try #require(try observer.fetch(FetchDescriptor<FinancialCategoryRecord>(
            predicate: #Predicate { $0.id == target }
        )).first)
        #expect(stored.name == "Groceries", "the user's edit was not saved by an import")
        #expect(try observer.fetch(FetchDescriptor<TransactionRecord>()).count == statementRows().count)
    }

    @Test("AC-3: a rollback in a shared context would take the user's unsaved edit with it, which is why the batch needs its own")
    func aRollbackInTheImportContextTakesAnUnsavedEditWithIt() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let groceries = try category(context)
        _ = try completeJanuary(in: context)

        groceries.name = "Renamed by the user"
        #expect(context.hasChanges)

        // The writer's own guard is what keeps this from happening: it refuses a context that already
        // holds the user's edits, which the test above proves. Here the guard is deliberately
        // bypassed, in the shape every write path in Sources uses, to show what that guard is
        // protecting: a transaction, a failure inside it, and a rollback in the catch. SwiftData's
        // rollback is context-wide and does not know which changes were the batch's.
        #expect(throws: StatementBatchProbeError.injectedFailure(afterSourceRowID: "row-2")) {
            try context.transaction {
                do {
                    context.insert(CategoryRecord(kindRawValue: "starter", name: "Imported probe row"))
                    throw StatementBatchProbeError.injectedFailure(afterSourceRowID: "row-2")
                } catch {
                    context.rollback()
                    throw error
                }
            }
        }

        // The batch's row is gone, and so is the user's rename: one rollback, two casualties.
        #expect(context.hasChanges == false)
        let insertedRows = try context.fetch(FetchDescriptor<CategoryRecord>())
            .filter { $0.name == "Imported probe row" }
        #expect(insertedRows.isEmpty)
        let target = groceries.id
        let stored = try #require(try context.fetch(FetchDescriptor<FinancialCategoryRecord>(
            predicate: #Predicate { $0.id == target }
        )).first)
        #expect(stored.name == "Groceries", "the rollback discarded an edit the import did not make")
    }

    // MARK: AC-4: a repeated source identity never causes a partial batch

    @Test("AC-4: two rows claiming the same source identity are refused before anything is written")
    func aRepeatedSourceRowIsRefusedBeforeAnythingIsWritten() throws {
        let container = try makeProbeContainer()
        let appContext = container.mainContext
        appContext.autosaveEnabled = false
        let groceries = try category(appContext)
        _ = try completeJanuary(in: appContext)

        let importContext = makeImportContext(container)
        var rows = statementRows()
        // The same statement row handed over twice, which is what a repeated import of an overlapping
        // statement produces.
        rows[2].sourceRowID = rows[0].sourceRowID

        #expect(throws: StatementBatchProbeError.duplicateSourceRow(sourceRowID: "row-1")) {
            _ = try StatementBatchProbe.write(
                rows,
                categoryID: groceries.id,
                accountingDay: 1,
                in: importContext,
                recordsProvenance: true
            )
        }

        let observer = ModelContext(container)
        #expect(try observer.fetch(FetchDescriptor<TransactionRecord>()).isEmpty)
        #expect(try observer.fetch(FetchDescriptor<ImportBatchProvenanceProbe>()).isEmpty)
        #expect(try observer.fetch(FetchDescriptor<TransactionAmendmentRecord>()).isEmpty)
    }

    @Test("AC-4: two rows with the same date, amount and description both survive when their source rows differ")
    func twoRowsWithTheSameValuesBothSurviveWhenTheirSourceRowsDiffer() throws {
        let container = try makeProbeContainer()
        let appContext = container.mainContext
        appContext.autosaveEnabled = false
        let groceries = try category(appContext)

        let importContext = makeImportContext(container)
        // A legitimate repeat: two coffees on the same day for the same amount. Collapsing these
        // would lose a movement the user made, which is why the identity is the source row and never
        // the values.
        let rows = [
            StatementRowProbe(
                sourceRowID: "row-1",
                dateISO: "2026-02-03",
                amountCanonical: "34.00",
                descriptionText: "Synthetic coffee"
            ),
            StatementRowProbe(
                sourceRowID: "row-2",
                dateISO: "2026-02-03",
                amountCanonical: "34.00",
                descriptionText: "Synthetic coffee"
            )
        ]
        let written = try StatementBatchProbe.write(
            rows,
            categoryID: groceries.id,
            accountingDay: 1,
            in: importContext,
            recordsProvenance: true
        )

        let observer = ModelContext(container)
        let transactions = try observer.fetch(FetchDescriptor<TransactionRecord>())
        #expect(transactions.count == 2)
        #expect(Set(transactions.map(\.id)) == Set(written.transactionIDs))
        #expect(try observer.fetch(FetchDescriptor<ImportBatchProvenanceProbe>()).count == 2)
    }

    // MARK: The two platform facts the boundary rests on

    @Test("A throw inside context.transaction does not undo the inserts it already made")
    func aThrowingTransactionLeavesItsInsertsPending() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        #expect(!context.hasChanges)

        #expect(throws: StatementBatchProbeError.injectedFailure(afterSourceRowID: "probe")) {
            try context.transaction {
                context.insert(CategoryRecord(kindRawValue: "starter", name: "Probe"))
                throw StatementBatchProbeError.injectedFailure(afterSourceRowID: "probe")
            }
        }

        // The store never received the row, so nothing is durable.
        let observer = ModelContext(container)
        #expect(try observer.fetch(FetchDescriptor<CategoryRecord>()).isEmpty)

        // Recorded, not required: on this platform the insert is still pending in the writing context,
        // so the next save of that context would commit a batch that reported failure. The boundary
        // does not depend on either behaviour: it rolls the context back before rethrowing.
        if context.hasChanges {
            try context.save()
            let afterSave = ModelContext(container)
            #expect(
                try afterSave.fetch(FetchDescriptor<CategoryRecord>()).count == 1,
                "a later save commits what the throw left behind"
            )
        }
    }

    @Test("Each existing per-row write path saves its row, so repeated single-row creates are not one commit")
    func theExistingPerRowWritePathsCommitEachRow() throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let groceries = try category(context)
        #expect(!context.hasChanges, "the fixture must leave a clean context or this proves nothing")

        let first = StatementRowProbe(
            sourceRowID: "row-1",
            dateISO: "2026-02-03",
            amountCanonical: "412.50",
            descriptionText: "Synthetic fuel"
        )
        _ = try TransactionManagement.create(
            try draft(first, categoryID: groceries.id),
            accountingDay: 1,
            in: context
        )
        // The row is durable the moment `create` returns: the context is clean and another context
        // already sees it. This is the finding, not a defect in `create`, which is a single-row API.
        #expect(!context.hasChanges)
        let afterFirst = ModelContext(container)
        #expect(try afterFirst.fetch(FetchDescriptor<TransactionRecord>()).count == 1)

        // The next row is refused. The first one stays, so a batch built from the per-row paths is a
        // sequence of commits with a partial import at the end of it.
        var refused = first
        refused.sourceRowID = "row-2"
        refused.amountCanonical = "-5.00"
        #expect(throws: TransactionError.amountNotPositive) {
            _ = try TransactionManagement.create(
                try draft(refused, categoryID: groceries.id),
                accountingDay: 1,
                in: context
            )
        }
        let afterRefusal = ModelContext(container)
        #expect(
            try afterRefusal.fetch(FetchDescriptor<TransactionRecord>()).count == 1,
            "the accepted row survived the refused one: there is no batch boundary here"
        )
    }
}
