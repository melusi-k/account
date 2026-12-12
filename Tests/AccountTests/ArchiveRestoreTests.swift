import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
struct ArchiveRestoreTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)
    private let fast = 1_000

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "restore-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private let categoryA = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private let categoryB = UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!
    private let commitmentA = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
    private let workingX = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    private let workingY = UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!

    /// A small but complete store: category, commitment, pause, working account with an entry.
    private func populate(
        _ context: ModelContext,
        categoryName: String = "Home",
        workingID: UUID? = nil
    ) throws {
        context.insert(CategoryRecord(id: categoryA, kindRawValue: "custom", name: categoryName, createdAt: t0, updatedAt: t0))
        context.insert(CommitmentRecord(
            id: commitmentA, name: "Rent", categoryID: categoryA, kindRawValue: "recurring",
            amountCanonical: "1200.50", currencyCode: "USD", createdAt: t0, updatedAt: t0
        ))
        context.insert(CommitmentPauseIntervalRecord(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!,
            commitmentID: commitmentA, startDateISO: "2026-02-01", createdAt: t0
        ))
        let working = WorkingAccountRecord(
            id: workingID ?? workingX, periodStartDateISO: "2026-01-01", periodEndDateISO: "2026-01-31",
            startedAt: t0, updatedAt: t0
        )
        context.insert(working)
        context.insert(WorkingAccountEntryRecord(workingAccountID: working.id, commitmentID: commitmentA, answerRawValue: "paid"))
        try context.save()
    }

    private func export(_ context: ModelContext, _ defaults: UserDefaults) throws -> ArchivePayload {
        try ArchiveExporter.export(from: context, defaults: defaults, now: t0)
    }

    // MARK: Replace

    @Test func replaceMakesTheStoreMatchTheArchive() throws {
        let source = try makeContext()
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        try populate(source)
        sourceDefaults.set(20, forKey: FirstLaunchSetup.accountingDayKey)
        sourceDefaults.set("EUR", forKey: FirstLaunchSetup.primaryCurrencyCodeKey)
        let payload = try export(source, sourceDefaults)

        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        target.insert(CategoryRecord(kindRawValue: "custom", name: "Old category"))
        target.insert(CommitmentRecord(name: "Old", categoryID: UUID(), kindRawValue: "onceOff"))
        try target.save()
        targetDefaults.set(1, forKey: FirstLaunchSetup.accountingDayKey)
        targetDefaults.set("ZAR", forKey: FirstLaunchSetup.primaryCurrencyCodeKey)
        targetDefaults.set(true, forKey: ReminderPreferences.midMonthNudgeEnabledKey)

        let summary = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)
        #expect(summary.counts == payload.counts)

        let after = try export(target, targetDefaults)
        #expect(after == payload)
        #expect(targetDefaults.integer(forKey: FirstLaunchSetup.accountingDayKey) == 20)
        #expect(targetDefaults.string(forKey: FirstLaunchSetup.primaryCurrencyCodeKey) == "EUR")
        #expect(targetDefaults.object(forKey: ReminderPreferences.midMonthNudgeEnabledKey) == nil)
    }

    @Test func replaceRejectsABrokenArchiveAndChangesNothing() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        try populate(source)
        var payload = try export(source, defaults)
        payload.commitments[0].categoryID = UUID()

        let target = try makeContext()
        target.insert(CategoryRecord(kindRawValue: "custom", name: "Keep me"))
        try target.save()
        let before = try export(target, defaults)

        #expect(throws: ArchiveError.self) {
            try ArchiveImporter.replace(payload, into: target, defaults: defaults)
        }
        #expect(try export(target, defaults) == before)
    }

    /// AC-035 interruption path: a replace interrupted after its records are reconciled
    /// but before the single save throws, rolls back, and leaves the persisted store
    /// exactly as it was, in memory and across a relaunch of the same file.
    @Test func anInterruptionBeforeTheSaveLeavesTheStoreAsItWas() throws {
        struct Interruption: Error {}
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source)
        let payload = try export(source, defaults)

        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("account.store")

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.autosaveEnabled = false
            context.insert(CategoryRecord(id: categoryA, kindRawValue: "custom", name: "Keep me", createdAt: t0, updatedAt: t0))
            try context.save()

            // The interruption lands after every record is reconciled, before the save.
            #expect(throws: Interruption.self) {
                try ArchiveImporter.replace(payload, into: context, defaults: defaults) {
                    throw Interruption()
                }
            }
            #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Keep me"])
            #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).isEmpty)
        }

        // A relaunch of the same file sees only what was ever confirmed.
        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self,
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Keep me"])
            #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)
        }
    }

    // MARK: Merge

    @Test func mergeIntoAnEmptyStoreAddsEverything() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        try populate(source)
        let payload = try export(source, defaults)

        let target = try makeContext()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        let summary = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        #expect(summary.inserted == 5)
        #expect(summary.conflicts.isEmpty)
        #expect(try export(target, targetDefaults).counts == payload.counts)
    }

    @Test func mergingTheSameArchiveTwiceAddsNothingTheSecondTime() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        try populate(source)
        let payload = try export(source, defaults)

        let target = try makeContext()
        _ = try ArchiveImporter.merge(payload, into: target, defaults: defaults)
        let second = try ArchiveImporter.merge(payload, into: target, defaults: defaults)
        #expect(second.inserted == 0)
        #expect(second.identical == 5)
        #expect(second.conflicts.isEmpty)
    }

    @Test func mergeKeepsBothSidesWhenIDsDiffer() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source)
        let payload = try export(source, defaults)

        let target = try makeContext()
        target.insert(CategoryRecord(id: categoryB, kindRawValue: "custom", name: "Local only"))
        try target.save()
        _ = try ArchiveImporter.merge(payload, into: target, defaults: defaults)
        let names = try target.fetch(FetchDescriptor<CategoryRecord>()).map(\.name).sorted()
        #expect(names == ["Home", "Local only"])
    }

    @Test func sameIDWithDifferentContentIsAConflictThatDefaultsToLocal() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source, categoryName: "Imported name")
        let payload = try export(source, defaults)

        let target = try makeContext()
        try populate(target, categoryName: "Local name")

        let preview = try ArchiveImporter.previewMerge(payload, into: target)
        #expect(preview.conflicts.map(\.label) == ["Imported name"])
        #expect(preview.conflicts.first?.kind == .category)
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).first?.name == "Local name")

        let kept = try ArchiveImporter.merge(payload, into: target, defaults: defaults)
        #expect(kept.keptLocal == 1)
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).first?.name == "Local name")

        let chosen = try ArchiveImporter.merge(payload, into: target, defaults: defaults, choices: [categoryA: .useImported])
        #expect(chosen.replacedByImport == 1)
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).first?.name == "Imported name")
    }

    @Test func previewDoesNotChangeTheStore() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source)
        let payload = try export(source, defaults)
        let target = try makeContext()
        let summary = try ArchiveImporter.previewMerge(payload, into: target)
        #expect(summary.inserted == 5)
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).isEmpty)
        #expect(try target.fetch(FetchDescriptor<WorkingAccountRecord>()).isEmpty)
    }

    @Test func archiveRecordForAnExistingPeriodVersionIsSkippedWithItsEntries() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source, workingID: workingY)
        let payload = try export(source, defaults)

        let target = try makeContext()
        try populate(target, workingID: workingX)
        let summary = try ArchiveImporter.merge(payload, into: target, defaults: defaults)
        #expect(summary.skippedDifferentIdentity == 1)
        #expect(summary.skippedChildren == 1)
        let accounts = try target.fetch(FetchDescriptor<WorkingAccountRecord>())
        #expect(accounts.map(\.id) == [workingX])
        let entries = try target.fetch(FetchDescriptor<WorkingAccountEntryRecord>())
        #expect(entries.count == 1)
        #expect(entries.allSatisfy { $0.workingAccountID == workingX })
    }

    @Test func localSettingsWinByDefaultAndImportedOnesAreAnExplicitChoice() throws {
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        sourceDefaults.set(20, forKey: FirstLaunchSetup.accountingDayKey)
        let payload = try export(try makeContext(), sourceDefaults)
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        targetDefaults.set(3, forKey: FirstLaunchSetup.accountingDayKey)
        _ = try ArchiveImporter.merge(payload, into: try makeContext(), defaults: targetDefaults)
        #expect(targetDefaults.integer(forKey: FirstLaunchSetup.accountingDayKey) == 3)
        _ = try ArchiveImporter.merge(payload, into: try makeContext(), defaults: targetDefaults, settings: .useImported)
        #expect(targetDefaults.integer(forKey: FirstLaunchSetup.accountingDayKey) == 20)
    }

    @Test func similarNameWithDifferentIDIsImportedSeparatelyOrSkippedNeverReplaced() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        source.insert(CategoryRecord(id: categoryB, kindRawValue: "custom", name: " home ", createdAt: t0, updatedAt: t0))
        source.insert(CommitmentRecord(name: "Rates", categoryID: categoryB, kindRawValue: "recurring"))
        try source.save()
        let payload = try export(source, defaults)

        let target = try makeContext()
        target.insert(CategoryRecord(id: categoryA, kindRawValue: "custom", name: "Home", createdAt: t0, updatedAt: t0))
        try target.save()

        let preview = try ArchiveImporter.previewMerge(payload, into: target)
        #expect(preview.similarNames.map(\.itemID) == [categoryB])
        #expect(preview.inserted == 2)

        let skipped = try ArchiveImporter.merge(payload, into: target, defaults: defaults, choices: [categoryB: .skipImported])
        #expect(skipped.skippedByChoice == 1)
        #expect(skipped.skippedChildren == 1)
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).count == 1)
        #expect(try target.fetch(FetchDescriptor<CommitmentRecord>()).isEmpty)

        let separate = try ArchiveImporter.merge(payload, into: target, defaults: defaults)
        #expect(separate.inserted == 2)
        let categories = try target.fetch(FetchDescriptor<CategoryRecord>())
        #expect(categories.count == 2)
        #expect(categories.contains { $0.id == categoryA && $0.name == "Home" })
    }

    @Test func replaceWithoutASafetyBackupIsRefusedAndChangesNothing() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source)
        let data = try ArchiveCodec.encode(try export(source, defaults))
        let target = try makeContext()
        target.insert(CategoryRecord(kindRawValue: "custom", name: "Keep me"))
        try target.save()
        #expect(throws: ArchiveError.safetyBackupRequired) {
            try ArchiveBackupService.restore(data, secret: nil, mode: .replace, into: target, defaults: defaults)
        }
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Keep me"])
    }

    @Test func mergeOnlyFillsSettingsThatAreNotSetLocally() throws {
        let (sourceDefaults, cleanSource) = try makeDefaults()
        defer { cleanSource() }
        sourceDefaults.set(20, forKey: FirstLaunchSetup.accountingDayKey)
        sourceDefaults.set("EUR", forKey: FirstLaunchSetup.primaryCurrencyCodeKey)
        let payload = try export(try makeContext(), sourceDefaults)

        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        targetDefaults.set(3, forKey: FirstLaunchSetup.accountingDayKey)
        _ = try ArchiveImporter.merge(payload, into: try makeContext(), defaults: targetDefaults, settings: .fillUnset)
        #expect(targetDefaults.integer(forKey: FirstLaunchSetup.accountingDayKey) == 3)
        #expect(targetDefaults.string(forKey: FirstLaunchSetup.primaryCurrencyCodeKey) == "EUR")
    }

    // MARK: Backup store and service

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("archive-tests-\(UUID().uuidString)")
        // Create it before anything is put in it. One test opens a ModelContainer at
        // account.store inside this directory, and without it CoreData logs a 512 (the parent
        // directory is missing, file-write-create denied) and then recovers by creating the
        // directory itself. The test passed either way, which is exactly why the noise went
        // unnoticed: a run that prints a store failure should not be the normal case.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func storeWritesListsNewestFirstAndNeverOverwrites() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ArchiveBackupStore(directory: directory, requiresEncryption: false)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        try store.write(Data("one".utf8), at: base)
        try store.write(Data("two".utf8), at: base.addingTimeInterval(60))
        try store.write(Data("three".utf8), at: base)
        try Data("x".utf8).write(to: directory.appendingPathComponent("notes.txt"))

        let files = try store.list()
        #expect(files.count == 3)
        #expect(files.first?.createdAt == base.addingTimeInterval(60))
        #expect(Set(files.map(\.name)).count == 3)
        #expect(try store.read(files[0]) == Data("two".utf8))
    }

    @Test func pruneKeepsTheNewest() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ArchiveBackupStore(directory: directory, requiresEncryption: false)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<5 { try store.write(Data("\(index)".utf8), at: base.addingTimeInterval(Double(index) * 60)) }
        #expect(try store.prune(keeping: 2) == 3)
        let files = try store.list()
        #expect(files.count == 2)
        #expect(try store.read(files[0]) == Data("4".utf8))
        #expect(try store.prune(keeping: 0) == 0)
    }

    @Test func emptyOrMissingFolderListsNothing() throws {
        let store = ArchiveBackupStore(directory: try tempDirectory(), requiresEncryption: false)
        #expect(try store.list().isEmpty)
    }

    @Test func iCloudStyleStoreRefusesUnencryptedBackups() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let store = ArchiveBackupStore(directory: directory, requiresEncryption: true)
        #expect(throws: ArchiveError.encryptionRequired) {
            try ArchiveBackupService.createBackup(from: try makeContext(), defaults: defaults, store: store, protection: .none)
        }
        #expect(try store.list().isEmpty)
    }

    @Test func encryptedBackupRoundTripsThroughReplace() throws {
        let directory = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source)
        let store = ArchiveBackupStore(directory: directory, requiresEncryption: true)
        let result = try ArchiveBackupService.createBackup(
            from: source, defaults: defaults, store: store,
            protection: .encrypted(passphrase: "pw", withRecoveryKey: true), now: t0, iterations: fast
        )
        #expect(result.recoveryKey != nil)
        let data = try store.read(result.file)
        #expect(ArchiveEncryption.isEncrypted(data))

        let target = try makeContext()
        let outcome = try ArchiveBackupService.restore(
            data, secret: .passphrase("pw"), mode: .replace, into: target, defaults: defaults
        ) {}
        guard case .replaced(let summary) = outcome else {
            Issue.record("expected a replace outcome")
            return
        }
        #expect(summary.counts.commitments == 1)
        #expect(try export(target, defaults).counts == (try export(source, defaults)).counts)

        let viaRecovery = try ArchiveBackupService.openArchive(data, secret: .recoveryKey(try #require(result.recoveryKey)))
        #expect(viaRecovery.counts.commitments == 1)
    }

    @Test func encryptedFileNeedsASecretAndPlainFileRefusesOne() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let payload = try export(try makeContext(), defaults)
        let plain = try ArchiveCodec.encode(payload)
        let sealed = try ArchiveEncryption.seal(plain, passphrase: "pw", withRecoveryKey: false, iterations: fast)
        #expect(throws: ArchiveError.encryptedNeedsSecret) { try ArchiveBackupService.openArchive(sealed.data, secret: nil) }
        #expect(throws: ArchiveError.wrongPassphrase) { try ArchiveBackupService.openArchive(sealed.data, secret: .passphrase("nope")) }
        #expect(throws: ArchiveError.secretNotAccepted) { try ArchiveBackupService.openArchive(plain, secret: .passphrase("pw")) }
        #expect(try ArchiveBackupService.openArchive(plain, secret: nil) == payload)
    }

    @Test func failedSafetyBackupStopsAReplace() throws {
        struct SafetyFailure: Error {}
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source)
        let data = try ArchiveCodec.encode(try export(source, defaults))

        let target = try makeContext()
        target.insert(CategoryRecord(kindRawValue: "custom", name: "Keep me"))
        try target.save()
        #expect(throws: SafetyFailure.self) {
            try ArchiveBackupService.restore(data, secret: nil, mode: .replace, into: target, defaults: defaults) {
                throw SafetyFailure()
            }
        }
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Keep me"])
    }

    @Test func safetyBackupRunsBeforeReplace() throws {
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let source = try makeContext()
        try populate(source)
        let data = try ArchiveCodec.encode(try export(source, defaults))
        let target = try makeContext()
        target.insert(CategoryRecord(kindRawValue: "custom", name: "Old"))
        try target.save()
        var namesAtSafetyBackup: [String] = []
        _ = try ArchiveBackupService.restore(data, secret: nil, mode: .replace, into: target, defaults: defaults) {
            namesAtSafetyBackup = try target.fetch(FetchDescriptor<CategoryRecord>()).map(\.name)
        }
        #expect(namesAtSafetyBackup == ["Old"])
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).map(\.name) == ["Home"])
    }
}
