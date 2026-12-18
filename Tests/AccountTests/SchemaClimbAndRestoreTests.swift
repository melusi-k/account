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
    private func writeVersionTenStore(at storeURL: URL) throws -> (accountID: UUID, movementIDs: [UUID]) {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV10.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = ModelContext(container)
        let account = FinancialAccountRecord(name: "Everyday",
                                             kindRawValue: FinancialAccountKind.bank.rawValue,
                                             currencyCode: "ZAR")
        let income = TransactionRecord(kindRawValue: TransactionKind.income.rawValue,
                                       amountCanonical: "12400", currencyCode: "ZAR",
                                       dateISO: "2026-12-17", periodStartISO: "2026-12-01",
                                       periodEndISO: "2026-12-31", accountID: account.id,
                                       descriptionText: "Salary")
        let expense = TransactionRecord(kindRawValue: TransactionKind.expense.rawValue,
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

        #expect(AccountCurrentSchema.versionIdentifier == Schema.Version(11, 0, 0))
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

    @Test("A backup taken on a version 10 store restores into the version 11 store")
    func backupFromVersionTenRestoresIntoEleven() throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")
        _ = try writeVersionTenStore(at: storeURL)

        // The backup an older build would have made, exported from that store as it stands.
        let oldSchema = Schema(versionedSchema: AccountSchemaV10.self)
        let oldContainer = try ModelContainer(for: oldSchema, configurations: ModelConfiguration(url: storeURL))
        let oldContext = ModelContext(oldContainer)
        let defaults = try #require(UserDefaults(suiteName: "climb-\(UUID().uuidString)"))
        let payload = try ArchiveExporter.export(from: oldContext, defaults: defaults, appVersion: "0.2.1112")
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
