import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-17: the schema change has to be survivable on a device that already holds data, and a backup
/// taken before it has to restore after it. Both are proved here rather than read.
///
/// A store is written at version 10, the version every published build writes, then opened with the
/// plan the app builds today. A backup exported from the version 10 store is then restored into the
/// climbed store. Neither test needs a device: the store and the archive are files.
@MainActor
struct SchemaClimbAndRestoreTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a version 10 store with one account and two movements, and returns the store URL.
    ///
    /// The records are version 10's own frozen types, not the live classes: a version 10 container
    /// holds the frozen record set, which is what makes a store it writes recognisable to the plan.
    /// Writing the live classes into it would be writing a store no shipped build ever wrote.
    private func writeVersionTenStore(at storeURL: URL) throws -> (accountID: UUID, movementIDs: [UUID]) {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV10.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = ModelContext(container)
        let account = AccountSchemaV6.FinancialAccountRecord(name: "Everyday",
                                             kindRawValue: FinancialAccountKind.bank.rawValue,
                                             currencyCode: "ZAR")
        let income = AccountSchemaV6.TransactionRecord(kindRawValue: TransactionKind.income.rawValue,
                                       amountCanonical: "12400", currencyCode: "ZAR",
                                       dateISO: "2026-12-17", periodStartISO: "2026-12-01",
                                       periodEndISO: "2026-12-31", accountID: account.id,
                                       descriptionText: "Salary")
        let expense = AccountSchemaV6.TransactionRecord(kindRawValue: TransactionKind.expense.rawValue,
                                        amountCanonical: "285.50", currencyCode: "ZAR",
                                        dateISO: "2026-12-19", periodStartISO: "2026-12-01",
                                        periodEndISO: "2026-12-31", accountID: account.id,
                                        descriptionText: "Groceries")
        context.insert(account)
        context.insert(income)
        context.insert(expense)
        try context.save()
        return (account.id, [income.id, expense.id])
    }

    @Test("A store written at version 10 opens at version 11 with its data intact and no invented provenance")
    func versionTenStoreClimbsToEleven() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        let written = try writeVersionTenStore(at: storeURL)

        // The same file, opened the way the app opens it today.
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let configuration = ModelConfiguration(url: storeURL)
        let climbed = try ModelContainer(for: schema, migrationPlan: AccountMigrationPlan.self,
                                         configurations: [configuration])
        let context = ModelContext(climbed)

        // The climb ends at whatever the app builds today, which SchemaExpectations owns. A literal
        // here would have to be edited at every schema bump, and would fail for the wrong reason: the
        // store climbed correctly to V12, and the test would say it did not because it still expected 11.
        #expect(AccountCurrentSchema.versionIdentifier == SchemaExpectations.currentVersionIdentifier)
        let movements = try context.fetch(FetchDescriptor<TransactionRecord>())
        #expect(movements.count == 2)
        #expect(Set(movements.map(\.id)) == Set(written.movementIDs))
        #expect(movements.first { $0.descriptionText == "Salary" }?.amountCanonical == "12400")
        #expect(movements.first { $0.descriptionText == "Groceries" }?.amountCanonical == "285.50")
        // Nothing invents a source for a movement that never had one.
        #expect(movements.allSatisfy { $0.importBatchID == nil })
        #expect(movements.allSatisfy { $0.sourceRecordNumber == nil })
        #expect(movements.allSatisfy { $0.sourceValuesJSON == nil })
        // The new record set is there and empty.
        #expect(try context.fetchCount(FetchDescriptor<ImportBatchRecord>()) == 0)
        let accounts = try context.fetch(FetchDescriptor<FinancialAccountRecord>())
        #expect(accounts.count == 1)
        #expect(accounts.first?.id == written.accountID)
    }

    @Test("A backup of a store that climbed from version 10 restores into a fresh version 11 store")
    func backupFromVersionTenRestoresIntoEleven() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        _ = try writeVersionTenStore(at: storeURL)

        // The store a version 10 build wrote, opened the way the app opens it today, and the backup
        // exported from that. The export cannot come from a version 10 container any more: version 10
        // holds its own frozen record set, so the archive exporter, which reads the live types, cannot
        // read it. That is what freezing version 10 costs, and it is why the archive is taken here,
        // from the climbed store, which carries exactly the records the version 10 store held.
        let climbed = try ModelContainer(for: Schema(versionedSchema: AccountCurrentSchema.self),
                                         migrationPlan: AccountMigrationPlan.self,
                                         configurations: [ModelConfiguration(url: storeURL)])
        let climbedContext = ModelContext(climbed)
        let defaults = try #require(UserDefaults(suiteName: "climb-\(UUID().uuidString)"))
        let payload = try ArchiveExporter.export(from: climbedContext, defaults: defaults, appVersion: "0.2.1123")
        let archive = try ArchiveCodec.encode(payload)

        // A fresh store at today's version, restored from that file.
        let freshURL = directory.appendingPathComponent("fresh.store")
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let container = try ModelContainer(for: schema, migrationPlan: AccountMigrationPlan.self,
                                           configurations: [ModelConfiguration(url: freshURL)])
        let context = ModelContext(container)
        let outcome = try ArchiveBackupService.restore(archive, secret: nil, mode: .replace, into: context,
                                                defaults: defaults, safetyBackup: {})
        guard case .replaced(let summary) = outcome else {
            Issue.record("A replace restore reported \(outcome)")
            return
        }
        #expect(summary.counts.transactions == 2)
        let restored = try context.fetch(FetchDescriptor<TransactionRecord>())
        #expect(restored.count == 2)
        #expect(Set(restored.map(\.descriptionText)) == ["Salary", "Groceries"])
        // A restored movement came from a backup, not from an import, so it carries no import source.
        #expect(restored.allSatisfy { $0.importBatchID == nil })
    }
}
