import Foundation
import SwiftData
import Testing
@testable import Account

/// Diagnostic for the CI-only silent test-host exits in PR #59
/// (ArchiveAutomaticBackupTests and ArchiveRestoreTests). Each stage adds exactly one
/// operation on top of the previous stage, so the stage that kills the test host names
/// the crashing call. Nothing here changes, retries or skips the failing tests; this
/// file only localizes. Remove it once the failing stage is found and fixed.
@MainActor
struct ArchiveCrashBisectTests {
    private let fast = 1_000
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeContext() throws -> ModelContext {
        try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV1.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        ).mainContext
    }

    private func makeDefaults() throws -> UserDefaults {
        let suite = "crash-bisect-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return defaults
    }

    private func makeStore() -> (ArchiveBackupStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("crash-bisect-\(UUID().uuidString)")
        return (ArchiveBackupStore(directory: directory, requiresEncryption: true), directory)
    }

    private func seedContext() throws -> ModelContext {
        let context = try makeContext()
        context.insert(CategoryRecord(kindRawValue: "custom", name: "One"))
        try context.save()
        return context
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    // MARK: Automatic-backup runner path (one more operation per stage)

    @Test func stage1ExportOnly() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        #expect(payload.counts.categories == 1)
    }

    @Test func stage2ContentChecksum() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        let checksum = try ArchiveCodec.contentChecksum(of: payload)
        #expect(checksum.count == 64)
    }

    @Test func stage3SealAndOpenInMemory() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        let sealed = try ArchiveEncryption.seal(
            try ArchiveCodec.encode(payload), passphrase: "pw",
            withRecoveryKey: false, iterations: fast
        )
        let reopened = try ArchiveBackupService.openArchive(sealed.data, secret: .passphrase("pw"))
        #expect(reopened == payload)
    }

    @Test func stage4CandidateWriteAndDiscard() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        let sealed = try ArchiveEncryption.seal(
            try ArchiveCodec.encode(payload), passphrase: "pw",
            withRecoveryKey: false, iterations: fast
        )
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let candidate = try store.writeCandidate(sealed.data)
        #expect(FileManager.default.fileExists(atPath: candidate.path))
        store.discardCandidate(candidate)
        #expect(!FileManager.default.fileExists(atPath: candidate.path))
    }

    @Test func stage5ReadBackPromoteAndRetention() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        let sealed = try ArchiveEncryption.seal(
            try ArchiveCodec.encode(payload), passphrase: "pw",
            withRecoveryKey: false, iterations: fast
        )
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let candidate = try store.writeCandidate(sealed.data)
        let written = try Data(contentsOf: candidate)
        let reopened = try ArchiveBackupService.openArchive(written, secret: .passphrase("pw"))
        #expect(reopened == payload)
        let file = try store.promote(candidate, at: t0)
        #expect(file.byteSize == sealed.data.count)
        #expect(try store.applyRetention(now: t0, calendar: utc) == 0)
        #expect(try store.list().count == 1)
    }

    @Test func stage6FullRunnerRun() throws {
        let defaults = try makeDefaults()
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = BackupState()
        state.markChanged()
        let outcome = AutomaticBackupRunner.run(
            enabled: true, state: &state, context: try seedContext(), defaults: defaults,
            store: store, passphrase: "pw", now: t0, calendar: utc, iterations: fast
        )
        guard case .backedUp = outcome else {
            Issue.record("expected a backup, got \(outcome)")
            return
        }
        #expect(try store.list().count == 1)
        #expect(!state.pendingChanges)
        #expect(state.lastContentChecksum != nil)
    }

    // MARK: Importer replace path

    @Test func replaceStage1ValidateOnly() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        #expect(ArchiveCodec.validate(payload).isEmpty)
    }

    @Test func replaceStage2ReplaceIntoAnEmptyStore() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        let target = try makeContext()
        let summary = try ArchiveImporter.replace(payload, into: target, defaults: defaults)
        #expect(summary.counts == payload.counts)
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).count == 1)
    }

    @Test func replaceStage3ReplaceWithLocalRecordsToDelete() throws {
        let defaults = try makeDefaults()
        let payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        let target = try makeContext()
        target.insert(CategoryRecord(kindRawValue: "custom", name: "Old category"))
        target.insert(CommitmentRecord(name: "Old", categoryID: UUID(), kindRawValue: "onceOff"))
        try target.save()
        let summary = try ArchiveImporter.replace(payload, into: target, defaults: defaults)
        #expect(summary.counts == payload.counts)
        let names = try target.fetch(FetchDescriptor<CategoryRecord>()).map(\.name)
        #expect(names == ["One"])
    }

    @Test func replaceStage4BrokenPayloadThrows() throws {
        let defaults = try makeDefaults()
        var payload = try ArchiveExporter.export(from: seedContext(), defaults: defaults, now: t0)
        payload.categories.append(payload.categories[0]) // duplicate id -> integrity error
        let target = try makeContext()
        #expect(throws: ArchiveError.self) {
            try ArchiveImporter.replace(payload, into: target, defaults: defaults)
        }
        #expect(try target.fetch(FetchDescriptor<CategoryRecord>()).isEmpty)
    }
}
