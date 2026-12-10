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

    private func transferDraft(from: UUID, to: UUID, value: String = "400.00") throws -> TransferDraft {
        var draft = TransferDraft()
        draft.fromAccountID = from
        draft.toAccountID = to
        draft.amount = try amount(value)
        draft.date = try date("2026-01-15")
        draft.descriptionText = "To savings"
        return draft
    }

    // MARK: An interrupted write

    @Test func anInterruptedWriteLeavesNoHalfTransferBehind() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let walletID: UUID
        let savingsID: UUID

        do {
            let context = try container(at: storeURL).mainContext
            let wallet = try FinancialAccountManagement.create(name: "Wallet", kind: .cash, currencyCode: "ZAR", in: context)
            let savings = try FinancialAccountManagement.create(name: "Savings", kind: .bank, currencyCode: "ZAR", in: context)
            walletID = wallet.id
            savingsID = savings.id
            try context.save()

            // What an interruption between the two ends would leave if the write were not one unit:
            // a debit with no counterpart, never saved. Autosave is off here so that the state under
            // test is exactly the unsaved one.
            context.autosaveEnabled = false
            context.insert(TransactionRecord(
                kindRawValue: TransactionKind.transfer.rawValue,
                amountCanonical: "400",
                currencyCode: "ZAR",
                dateISO: "2026-01-15",
                periodStartISO: "2026-01-01",
                periodEndISO: "2026-01-31",
                accountID: wallet.id,
                transferDirectionRawValue: TransferDirection.debit.rawValue,
                descriptionText: "To savings",
                createdAt: t0,
                updatedAt: t0
            ))
        }

        let reopened = try container(at: storeURL)
        let context = reopened.mainContext
        // Nothing of the interrupted write is in the store, so there is no half pair to clean up.
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
        #expect(try FinancialAccountManagement.balance(id: walletID, in: context).calculated == 0)
        #expect(try FinancialAccountManagement.balance(id: savingsID, in: context).calculated == 0)

        // And the register still records a real transfer on that store.
        let (debit, credit) = try TransactionManagement.recordTransfer(
            try transferDraft(from: walletID, to: savingsID),
            accountingDay: 1,
            in: context,
            now: t0
        )
        try context.save()
        #expect(debit.linkedTransactionID == credit.id)
        #expect(try FinancialAccountManagement.balance(id: walletID, in: context).calculated == -400)
        #expect(try FinancialAccountManagement.balance(id: savingsID, in: context).calculated == 400)
    }

    @Test func aRefusedTransferLeavesNothingToRecover() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let walletID: UUID

        do {
            let context = try container(at: storeURL).mainContext
            let wallet = try FinancialAccountManagement.create(name: "Wallet", kind: .cash, currencyCode: "ZAR", in: context)
            let dollars = try FinancialAccountManagement.create(name: "Dollars", kind: .bank, currencyCode: "USD", in: context)
            walletID = wallet.id
            try context.save()

            // The refusal happens before the first insert, so there is nothing on disk to repair.
            #expect(throws: TransactionError.accountCurrencyMismatch) {
                try TransactionManagement.recordTransfer(
                    try transferDraft(from: wallet.id, to: dollars.id),
                    accountingDay: 1,
                    in: context
                )
            }
            #expect(throws: TransactionError.transferNeedsTwoAccounts) {
                var draft = try transferDraft(from: wallet.id, to: dollars.id)
                draft.toAccountID = nil
                _ = try TransactionManagement.recordTransfer(draft, accountingDay: 1, in: context)
            }
            try context.save()
        }

        let context = try container(at: storeURL).mainContext
        #expect(try TransactionManagement.transactions(in: context).isEmpty)
        #expect(try FinancialAccountManagement.balance(id: walletID, in: context).calculated == 0)
    }

    // MARK: An existing store at the previous version

    /// A store written at version 4 opens at version 5 through the plan, with its rows intact and the
    /// new records usable.
    ///
    /// What this proves and what it does not, stated plainly because the difference matters: the
    /// fixture is written with the live `AccountSchemaV4` types, so it carries the schema version the
    /// plan knows and the stage migrates it. A store written by the published 0.2.594 build has a
    /// version 4 record set whose `TransactionRecord` had no description field, so its schema
    /// checksum is not the one this repository's version 4 computes, and that exact store cannot be
    /// reconstructed from the current code. Proving that path needs a store file captured from a
    /// 0.2.594 build (device or simulator) committed as a test fixture and opened through this same
    /// plan; until then it stays device-verified only, and docs/FIN-19-ACCOUNTS-NOTES.md says so.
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
        #expect(!versionFourModels.contains(ObjectIdentifier(FinancialAccountRecord.self)))
        #expect(!versionFourModels.contains(ObjectIdentifier(TransactionAmendmentRecord.self)))
        #expect(versionFiveModels.contains(ObjectIdentifier(FinancialAccountRecord.self)))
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

        // The records version 5 adds are usable on the migrated store.
        let wallet = try FinancialAccountManagement.create(name: "Wallet", kind: .cash, currencyCode: "ZAR", in: context)
        let savings = try FinancialAccountManagement.create(name: "Savings", kind: .bank, currencyCode: "ZAR", in: context)
        let (debit, credit) = try TransactionManagement.recordTransfer(
            try transferDraft(from: wallet.id, to: savings.id),
            accountingDay: 1,
            in: context,
            now: t0
        )
        #expect(debit.linkedTransactionID == credit.id)
        #expect(try FinancialAccountManagement.balance(id: savings.id, in: context).calculated == 400)
        try context.save()

        // And the register read from the migrated store still sees the version 4 row.
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
        #expect(try TransactionManagement.transactions(in: january, in: context).count == 3)
    }
}
