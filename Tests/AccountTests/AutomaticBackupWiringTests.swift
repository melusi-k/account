import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-17: the automatic backup path, end to end. Before this, the switch was a preference with a
/// tested policy and nothing that ran it: nothing flagged a change and nothing called the runner, so a
/// green switch could never produce a file.
///
/// These prove the three missing pieces together: enabling asks for a passphrase and keeps it in the
/// vault, the coordinator flags a change and runs the policy when the app comes forward, a backup file
/// is actually written, and what it holds restores.
@MainActor
struct AutomaticBackupWiringTests {
    private final class MemoryVault: AutomaticBackupPassphraseVault {
        var stored: String?
        func save(_ passphrase: String) throws { stored = passphrase }
        func passphrase() -> String? { stored }
        func remove() { stored = nil }
    }

    private struct Fixture {
        let directory: URL
        let store: ArchiveBackupStore
        let container: ModelContainer
        let defaults: UserDefaults
        let defaultsName: String
    }

    private func fixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let container = try ModelContainer(for: schema, migrationPlan: AccountMigrationPlan.self,
                                           configurations: [ModelConfiguration(url: directory.appendingPathComponent("store.store"))])
        let name = "backup-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let backups = directory.appendingPathComponent("Backups")
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        return Fixture(directory: directory, store: ArchiveBackupStore(directory: backups, requiresEncryption: true),
                       container: container, defaults: defaults, defaultsName: name)
    }

    private func cleanup(_ fixture: Fixture) {
        UserDefaults.standard.removePersistentDomain(forName: fixture.defaultsName)
        try? FileManager.default.removeItem(at: fixture.directory)
    }

    private func addMovement(to container: ModelContainer, description: String) throws {
        let context = ModelContext(container)
        let account = FinancialAccountRecord(name: "Everyday", kindRawValue: FinancialAccountKind.bank.rawValue,
                                             currencyCode: "ZAR")
        context.insert(account)
        context.insert(TransactionRecord(kindRawValue: TransactionKind.expense.rawValue,
                                         amountCanonical: "42", currencyCode: "ZAR", dateISO: "2026-12-18",
                                         periodStartISO: "2026-12-01", periodEndISO: "2026-12-31",
                                         accountID: account.id, descriptionText: description))
        try context.save()
    }

    private func backupFiles(_ fixture: Fixture) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: fixture.store.directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == ArchiveBackupStore.fileExtension }
    }

    @Test("Turning automatic backup on keeps the passphrase, and coming forward writes a backup that restores")
    func enableChangeForegroundWritesARestorableBackup() throws {
        let fixture = try fixture()
        defer { cleanup(fixture) }
        let vault = MemoryVault()

        // Turning it on: the passphrase is typed now, kept in the vault, and only then is the switch on.
        try AutomaticBackupCoordinator.enable(passphrase: "correct horse", confirm: "correct horse",
                                              vault: vault, defaults: fixture.defaults)
        #expect(AutomaticBackupPreferences.isEnabled(in: fixture.defaults))
        #expect(vault.stored == "correct horse")
        #expect(try backupFiles(fixture).isEmpty)

        // Something changes in the store.
        try addMovement(to: fixture.container, description: "Coffee beans")

        // The app comes to the foreground.
        let context = ModelContext(fixture.container)
        let outcome = AutomaticBackupCoordinator.runIfDue(defaults: fixture.defaults, vault: vault,
                                                          context: context, store: fixture.store)
        #expect(outcome.ran)
        guard case .some(.backedUp(let file)) = outcome.result else {
            Issue.record("A due run reported \(String(describing: outcome.result))")
            return
        }
        let written = try backupFiles(fixture)
        #expect(written.count == 1)
        #expect(written.first?.lastPathComponent == file.name)
        #expect(AutomaticBackupPreferences.state(in: fixture.defaults).lastSuccessAt != nil)

        // What it holds restores into a fresh store.
        let data = try Data(contentsOf: #require(written.first))
        let freshURL = fixture.directory.appendingPathComponent("restored.store")
        let schema = Schema(versionedSchema: AccountCurrentSchema.self)
        let fresh = try ModelContainer(for: schema, migrationPlan: AccountMigrationPlan.self,
                                       configurations: [ModelConfiguration(url: freshURL)])
        let restoredContext = ModelContext(fresh)
        let restore = try ArchiveBackupService.restore(data, secret: .passphrase("correct horse"), mode: .replace,
                                                into: restoredContext, defaults: fixture.defaults,
                                                safetyBackup: {})
        guard case .replaced(let summary) = restore else {
            Issue.record("A replace restore reported \(restore)")
            return
        }
        #expect(summary.counts.transactions == 1)
        #expect(try restoredContext.fetch(FetchDescriptor<TransactionRecord>()).first?.descriptionText == "Coffee beans")

        // A second foreground the same day writes nothing: one backup a day, and the limit holds.
        let second = AutomaticBackupCoordinator.runIfDue(defaults: fixture.defaults, vault: vault,
                                                         context: context, store: fixture.store)
        guard case .some(.waiting) = second.result else {
            Issue.record("A second run the same day reported \(String(describing: second.result))")
            return
        }
        #expect(try backupFiles(fixture).count == 1)
    }

    @Test("An enabled switch with no passphrase in the vault runs nothing and says so")
    func enabledWithoutPassphraseRunsNothing() throws {
        let fixture = try fixture()
        defer { cleanup(fixture) }
        let vault = MemoryVault()
        AutomaticBackupPreferences.setEnabled(true, in: fixture.defaults)
        try addMovement(to: fixture.container, description: "Bus fare")
        let outcome = AutomaticBackupCoordinator.runIfDue(defaults: fixture.defaults, vault: vault,
                                                          context: ModelContext(fixture.container), store: fixture.store)
        #expect(outcome.ran == false)
        #expect(outcome.result == .failed("no passphrase"))
        #expect(try backupFiles(fixture).isEmpty)
    }

    @Test("Turning it off forgets the passphrase and stops the runs")
    func disableForgetsTheSecret() throws {
        let fixture = try fixture()
        defer { cleanup(fixture) }
        let vault = MemoryVault()
        try AutomaticBackupCoordinator.enable(passphrase: "a passphrase", confirm: "a passphrase",
                                              vault: vault, defaults: fixture.defaults)
        AutomaticBackupCoordinator.disable(vault: vault, defaults: fixture.defaults)
        #expect(AutomaticBackupPreferences.isEnabled(in: fixture.defaults) == false)
        #expect(vault.stored == nil)
        try addMovement(to: fixture.container, description: "Tea")
        let outcome = AutomaticBackupCoordinator.runIfDue(defaults: fixture.defaults, vault: vault,
                                                          context: ModelContext(fixture.container), store: fixture.store)
        #expect(outcome.ran == false)
        #expect(try backupFiles(fixture).isEmpty)
    }

    @Test("A passphrase that does not repeat is refused, and the switch stays off")
    func mismatchedPassphraseIsRefused() throws {
        let fixture = try fixture()
        defer { cleanup(fixture) }
        let vault = MemoryVault()
        #expect(throws: AutomaticBackupError.noPassphrase) {
            try AutomaticBackupCoordinator.enable(passphrase: "one", confirm: "two",
                                                  vault: vault, defaults: fixture.defaults)
        }
        #expect(AutomaticBackupPreferences.isEnabled(in: fixture.defaults) == false)
        #expect(vault.stored == nil)
    }
}
