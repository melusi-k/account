import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-07 AC-6: "transaction data survives relaunch and failure recovery". Relaunch is covered in
/// `TransactionTests.movementsSurviveRelaunch`; this file covers the failure half: an interrupted write
/// that never reached the store, a refusal that must leave nothing behind, and an existing store that
/// has to open at the new schema version with its rows intact.
///
/// Every store here is opened through `withStore`, which holds its container in a local for the whole
/// body and releases it on return. A container created as a temporary and asked for its main context
/// is not kept alive by that context, and a context whose container has gone is a trap waiting to
/// happen; a test that kills the host proves nothing about recovery.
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

    /// Opens the store the way the app does, runs `body` with the container, and closes it again when
    /// `body` returns. The container is a local of this function, so it outlives every context the body
    /// takes from it, and it is gone before the next step opens the same store.
    private func withStore<T>(at storeURL: URL, _ body: (ModelContainer) throws -> T) throws -> T {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        return try body(container)
    }

    /// Opens the store as a version 4 build wrote it: no migration plan, no version 5 records.
    private func withVersionFourStore<T>(at storeURL: URL, _ body: (ModelContainer) throws -> T) throws -> T {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV4.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        return try body(container)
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
        var savedID: UUID?
        var groceriesID: UUID?

        try withStore(at: storeURL) { container in
            let context = container.mainContext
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

            // What an interruption before the save leaves: a second movement the user typed into a
            // context that is never saved. Autosave is off on that context so the state under test is
            // exactly the unsaved one, and the context is discarded when this step ends.
            let interrupted = ModelContext(container)
            interrupted.autosaveEnabled = false
            interrupted.insert(TransactionRecord(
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

        let expenseID = try #require(savedID)
        let categoryID = try #require(groceriesID)

        try withStore(at: storeURL) { container in
            let context = container.mainContext
            // Nothing of the interrupted write is in the store, and the movement that was saved is
            // exactly as it was written.
            #expect(try TransactionManagement.transactions(in: context).map(\.id) == [expenseID])
            let restored = try #require(try TransactionManagement.transaction(id: expenseID, in: context))
            #expect(restored.amountCanonical == "400")
            #expect(restored.categoryID == categoryID)

            // And the register still records a real movement on that store.
            let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
            let totals = try TransactionManagement.actuals(in: january, in: context)
            #expect(totals.expenseCount == 1)
            #expect(totals.expenses["ZAR"] == 400)

            _ = try TransactionManagement.create(
                try draft(value: "250.00", iso8601: "2026-01-16", text: "Petrol", categoryID: categoryID),
                accountingDay: 1,
                in: context,
                now: t0
            )
            try context.save()
            #expect(try TransactionManagement.transactions(in: january, in: context).count == 2)
        }
    }

    // MARK: A refused write

    @Test func aRefusedWriteLeavesNothingToRecover() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        var expenseID: UUID?

        try withStore(at: storeURL) { container in
            let context = container.mainContext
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
            // A second refusal, this time on a movement that never had a category: the register
            // says what is missing and writes nothing.
            #expect(throws: TransactionError.categoryRequired(kind: .expense)) {
                try TransactionManagement.create(
                    try draft(value: "25.00", iso8601: "2026-01-18", text: "Tip", categoryID: nil),
                    accountingDay: 1,
                    in: context
                )
            }
            try context.save()
        }

        let savedID = try #require(expenseID)
        try withStore(at: storeURL) { container in
            let context = container.mainContext
            #expect(try TransactionManagement.transactions(in: context).map(\.id) == [savedID])
            let restored = try #require(try TransactionManagement.transaction(id: savedID, in: context))
            #expect(restored.amountCanonical == "400")
            #expect(restored.kindRawValue == TransactionKind.expense.rawValue)
        }
    }

    // MARK: An existing store at the previous version

    /// A store written at version 4 opens at the current version through the plan, with its rows
    /// intact and the records the later stages add usable.
    ///
    /// What this proves and what it does not, stated plainly because the difference matters: the
    /// fixture is written with `AccountSchemaV4`'s own types, which are now frozen at the shape the
    /// published build wrote. Version 4 changed no record shape, so its record set carries version 3's
    /// frozen `TransactionRecord`: seventeen properties and no description field. The row therefore
    /// comes through the stage with version 5's default description, which is what this asserts.
    ///
    /// This is still a store this repository writes. The independent proof, from a store the
    /// published v0.2.594 build wrote with its own definitions, is `ShippedStoreOpensTests`.
    @Test func aStoreWrittenAtVersionFourOpensAtTheCurrentVersionAndKeepsItsRows() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let transactionID = UUID()
        let writtenAt = Date(timeIntervalSinceReferenceDate: 799_000_000.5)

        try withVersionFourStore(at: storeURL) { container in
            let context = container.mainContext
            // Version 4's record set is version 3's, frozen: no description field exists there yet,
            // which is why the row is written with the frozen type rather than the live class.
            context.insert(AccountSchemaV3.TransactionRecord(
                id: transactionID,
                kindRawValue: TransactionKind.expense.rawValue,
                amountCanonical: "412.5",
                currencyCode: "ZAR",
                dateISO: "2026-01-10",
                periodStartISO: "2026-01-01",
                periodEndISO: "2026-01-31",
                note: "card",
                createdAt: writtenAt,
                updatedAt: writtenAt
            ))
            try context.save()
        }

        // A version's record set cannot hold what the next one adds, which is why each stage exists.
        let versionFourModels = Set(AccountSchemaV4.models.map(ObjectIdentifier.init))
        let versionFiveModels = Set(AccountSchemaV5.models.map(ObjectIdentifier.init))
        let versionSixModels = Set(AccountSchemaV6.models.map(ObjectIdentifier.init))
        // A version that is no longer current names frozen copies, not the live classes, so the
        // identity each one is checked against is the copy that version lists.
        #expect(!versionFourModels.contains(ObjectIdentifier(AccountSchemaV6.TransactionAmendmentRecord.self)))
        #expect(versionFiveModels.contains(ObjectIdentifier(AccountSchemaV6.TransactionAmendmentRecord.self)))
        #expect(!versionFiveModels.contains(ObjectIdentifier(AccountSchemaV6.FinancialAccountRecord.self)))
        #expect(versionSixModels.contains(ObjectIdentifier(AccountSchemaV6.FinancialAccountRecord.self)))
        #expect(versionSixModels.contains(ObjectIdentifier(AccountSchemaV6.TransactionAmendmentRecord.self)))

        try withStore(at: storeURL) { container in
            let context = container.mainContext
            let restored = try #require(try TransactionManagement.transaction(id: transactionID, in: context))
            #expect(restored.amountCanonical == "412.5")
            #expect(restored.currencyCode == "ZAR")
            #expect(restored.dateISO == "2026-01-10")
            #expect(restored.periodStartISO == "2026-01-01")
            #expect(restored.descriptionText == "", "the description field arrived with version 5, so the migrated row carries its default")
            #expect(restored.note == "card")

            // The record version 5 adds is usable on the migrated store: the version 4 row's period
            // is completed and a correction to it is written through the amendment path.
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

            // The record version 6 adds is usable there too: two accounts, and a transfer between
            // them written as one pair.
            let wallet = try FinancialAccountManagement.create(name: "Wallet", kind: .cash, currencyCode: "ZAR", in: context)
            let savings = try FinancialAccountManagement.create(name: "Savings", kind: .bank, currencyCode: "ZAR", in: context)
            var transfer = TransferDraft()
            transfer.fromAccountID = wallet.id
            transfer.toAccountID = savings.id
            transfer.amount = try amount("400.00")
            transfer.date = try date("2026-02-10")
            transfer.descriptionText = "To savings"
            let (debit, credit) = try TransactionManagement.recordTransfer(transfer, accountingDay: 1, in: context, now: t0)
            #expect(debit.linkedTransactionID == credit.id)
            #expect(try FinancialAccountManagement.balance(id: wallet.id, in: context).calculated == -400)
            #expect(try FinancialAccountManagement.balance(id: savings.id, in: context).calculated == 400)
            let february = try AccountingCalendarEngine.period(containing: try date("2026-02-15"), accountingDay: 1)
            #expect(try TransactionManagement.transactions(in: february, in: context).count == 2)
        }
    }

    // MARK: A transfer pair, which is two records and one movement

    @Test func aTransferPairSurvivesRelaunch() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        var walletID: UUID?
        var savingsID: UUID?

        try withStore(at: storeURL) { container in
            let context = container.mainContext
            let wallet = try FinancialAccountManagement.create(name: "Wallet", kind: .cash, currencyCode: "ZAR", in: context)
            let savings = try FinancialAccountManagement.create(name: "Savings", kind: .bank, currencyCode: "ZAR", in: context)
            walletID = wallet.id
            savingsID = savings.id
            var transfer = TransferDraft()
            transfer.fromAccountID = wallet.id
            transfer.toAccountID = savings.id
            transfer.amount = try amount("400.00")
            transfer.date = try date("2026-01-15")
            transfer.descriptionText = "To savings"
            let (debit, credit) = try TransactionManagement.recordTransfer(transfer, accountingDay: 1, in: context, now: t0)
            #expect(debit.linkedTransactionID == credit.id)
            #expect(credit.linkedTransactionID == debit.id)
            try context.save()
        }

        let wallet = try #require(walletID)
        let savings = try #require(savingsID)
        try withStore(at: storeURL) { container in
            let context = container.mainContext
            let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
            let pair = try TransactionManagement.transactions(in: january, in: context)
            #expect(pair.count == 2)
            #expect(pair.allSatisfy { $0.kindRawValue == TransactionKind.transfer.rawValue })
            let debit = try #require(pair.first { $0.transferDirection == .debit })
            let credit = try #require(pair.first { $0.transferDirection == .credit })
            #expect(debit.linkedTransactionID == credit.id)
            #expect(credit.linkedTransactionID == debit.id)
            #expect(debit.amountCanonical == "400")
            #expect(credit.amountCanonical == "400")
            #expect(debit.accountID == wallet)
            #expect(credit.accountID == savings)
            #expect(try FinancialAccountManagement.balance(id: wallet, in: context).calculated == -400)
            #expect(try FinancialAccountManagement.balance(id: savings, in: context).calculated == 400)
        }
    }
}
