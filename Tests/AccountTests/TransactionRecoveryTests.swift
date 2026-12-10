import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-07 AC-6: "transaction data survives relaunch and failure recovery". Relaunch is covered in
/// `TransactionTests.movementsSurviveRelaunch`; this file covers the failure half: an interrupted write
/// that never reached the store, a refusal that must leave nothing behind, and an existing store that
/// has to open at the new schema version with its rows intact.
@MainActor
struct TransactionRecoveryTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    // MARK: Fixtures

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fin07-recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func container(at storeURL: URL) throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(url: storeURL)
        )
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    private func draft(
        kind: TransactionKind = .expense,
        value: String = "400.00",
        iso8601: String = "2026-01-15",
        text: String = "Groceries",
        categoryID: UUID?,
        refundedTransactionID: UUID? = nil
    ) throws -> TransactionDraft {
        var draft = TransactionDraft()
        draft.kind = kind
        draft.amount = try amount(value)
        draft.date = try date(iso8601)
        draft.descriptionText = text
        draft.categoryID = categoryID
        draft.refundedTransactionID = refundedTransactionID
        return draft
    }

    /// Completes the period's monthly account, which is what makes the period history.
    private func completeAccount(for period: AccountingPeriod, in context: ModelContext) throws {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let starter = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var commitment = CommitmentDraft()
        commitment.name = "Annual insurance"
        commitment.categoryID = starter.id
        commitment.kind = .onceOff
        commitment.onceOffDueDate = period.startDate
        commitment.amountText = ""
        let validated = try #require(CommitmentDraftValidation.validated(commitment))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)

        let account = try #require(try MonthlyAccountStore.begin(period: period, in: context))
        let entries = try MonthlyAccountStore.walkthroughEntries(for: account.id, sort: .alphabetical, in: context)
        #expect(!entries.isEmpty, "the period must have an entry, or completion proves nothing")
        for entry in entries {
            try MonthlyAccountStore.recordAnswer(entryID: entry.id, answer: .kept, note: nil, in: context)
        }
        _ = try AccountHistoryStore.complete(accountID: account.id, in: context, now: t0)
    }

    // MARK: An interrupted write

    @Test func anInterruptedWriteLeavesNothingBehind() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let groceriesID: UUID
        let savedID: UUID

        do {
            let context = try container(at: storeURL).mainContext
            let groceries = try category(context, "Groceries")
            groceriesID = groceries.id
            let saved = try TransactionManagement.create(
                try draft(categoryID: groceries.id),
                accountingDay: 1,
                in: context,
                now: t0
            )
            savedID = saved.id
            try context.save()

            // What an interruption before the save leaves: a second movement the user typed that
            // never reached the store. Autosave is off here so the state under test is exactly the
            // unsaved one, and the container goes away without writing it.
            context.autosaveEnabled = false
            context.insert(TransactionRecord(
                id: UUID(),
                kindRawValue: TransactionKind.expense.rawValue,
                amountCanonical: "250",
                currencyCode: "ZAR",
                dateISO: "2026-01-16",
                periodStartISO: "2026-01-01",
                periodEndISO: "2026-01-31",
                categoryID: groceries.id,
                descriptionText: "Petrol",
                createdAt: t0,
                updatedAt: t0
            ))
        }

        let reopened = try container(at: storeURL)
        let context = reopened.mainContext
        // Nothing of the interrupted write is in the store, and the movement that was saved is
        // exactly as it was written.
        #expect(try TransactionManagement.transactions(in: context).map(\.id) == [savedID])
        let restored = try #require(try TransactionManagement.transaction(id: savedID, in: context))
        #expect(restored.amountCanonical == "400")
        #expect(restored.categoryID == groceriesID)

        // And the register still records a real movement on that store.
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
        let totals = try TransactionManagement.actuals(in: january, in: context)
        #expect(totals.expenseCount == 1)
        #expect(totals.expenses["ZAR"] == 400)

        _ = try TransactionManagement.create(
            try draft(value: "250.00", iso8601: "2026-01-16", text: "Petrol", categoryID: groceriesID),
            accountingDay: 1,
            in: context,
            now: t0
        )
        try context.save()
        #expect(try TransactionManagement.transactions(in: january, in: context).count == 2)
    }

    // MARK: A refused write

    @Test func aRefusedWriteLeavesNothingToRecover() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let expenseID: UUID

        do {
            let context = try container(at: storeURL).mainContext
            let groceries = try category(context, "Groceries")
            let expense = try TransactionManagement.create(
                try draft(categoryID: groceries.id),
                accountingDay: 1,
                in: context,
                now: t0
            )
            expenseID = expense.id
            try context.save()

            // The refusals happen before the first insert, so there is nothing on disk to repair.
            #expect(throws: TransactionError.refundExceedsTheExpense(remainingCanonical: "400", currencyCode: "ZAR")) {
                try TransactionManagement.create(
                    try draft(kind: .refund, value: "500.00", iso8601: "2026-01-20", text: "Return", categoryID: groceries.id, refundedTransactionID: expense.id),
                    accountingDay: 1,
                    in: context
                )
            }
            #expect(throws: TransactionError.expenseHasRefunds) {
                try TransactionManagement.delete(id: expense.id, in: context)
            }
            try context.save()
        }

        let context = try container(at: storeURL).mainContext
        #expect(try TransactionManagement.transactions(in: context).map(\.id) == [expenseID])
        let restored = try #require(try TransactionManagement.transaction(id: expenseID, in: context))
        #expect(restored.amountCanonical == "400")
        #expect(restored.kindRawValue == TransactionKind.expense.rawValue)
    }

    // MARK: An existing store at the previous version

    /// A store written at version 4 opens at version 5 through the plan, with its rows intact and the
    /// new record usable.
    ///
    /// What this proves and what it does not, stated plainly because the difference matters: the
    /// fixture is written with the live `AccountSchemaV4` types, so it carries the schema version the
    /// plan knows and the stage migrates it. A store written by the published 0.2.594 build has a
    /// version 4 record set whose `TransactionRecord` had no description field, so its schema
    /// checksum is not the one this repository's version 4 computes, and that exact store cannot be
    /// reconstructed from the current code. Proving that path needs a store file captured from a
    /// 0.2.594 build (device or simulator) committed as a test fixture and opened through this same
    /// plan; until then it stays device-verified only, and docs/FIN-07-REVIEW-FIXES.md says so.
    @Test func aStoreWrittenAtVersionFourOpensAtVersionFiveAndKeepsItsRows() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let transactionID = UUID()
        let writtenAt = Date(timeIntervalSinceReferenceDate: 799_000_000.5)

        do {
            // Written the way a version 4 build wrote it: no migration plan, no version 5 records.
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV4.self),
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(TransactionRecord(
                id: transactionID,
                kindRawValue: TransactionKind.expense.rawValue,
                amountCanonical: "412.5",
                currencyCode: "ZAR",
                dateISO: "2026-01-10",
                periodStartISO: "2026-01-01",
                periodEndISO: "2026-01-31",
                descriptionText: "Weekend shop",
                note: "card",
                createdAt: writtenAt,
                updatedAt: writtenAt
            ))
            try context.save()
        }

        // The version 4 record set cannot hold what version 5 adds, which is why the stage exists.
        let versionFourModels = Set(AccountSchemaV4.models.map(ObjectIdentifier.init))
        let versionFiveModels = Set(AccountSchemaV5.models.map(ObjectIdentifier.init))
        #expect(!versionFourModels.contains(ObjectIdentifier(TransactionAmendmentRecord.self)))
        #expect(versionFiveModels.contains(ObjectIdentifier(TransactionAmendmentRecord.self)))

        let container = try container(at: storeURL)
        let context = container.mainContext
        let restored = try #require(try TransactionManagement.transaction(id: transactionID, in: context))
        #expect(restored.amountCanonical == "412.5")
        #expect(restored.currencyCode == "ZAR")
        #expect(restored.dateISO == "2026-01-10")
        #expect(restored.periodStartISO == "2026-01-01")
        #expect(restored.descriptionText == "Weekend shop")
        #expect(restored.note == "card")

        // The record version 5 adds is usable on the migrated store: the version 4 row's period is
        // completed and a correction to it is written through the amendment path.
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
        try completeAccount(for: january, in: context)
        let groceries = try category(context, "Groceries")
        let written = try TransactionAmendmentManagement.record(
            try draft(kind: .expense, value: "88.00", iso8601: "2026-01-12", text: "Pharmacy", categoryID: groceries.id),
            reason: "Paid by card, not cash",
            accountingDay: 1,
            in: context,
            now: t0
        )
        #expect(written.amendment.kind == .created)
        #expect(written.amendment.periodStartISO == "2026-01-01")
        #expect(written.amendment.reason == "Paid by card, not cash")
        try context.save()

        // And the register read from the migrated store still sees both the version 4 row and the
        // movement the amendment added.
        #expect(try TransactionManagement.transactions(in: january, in: context).count == 2)
    }
}
