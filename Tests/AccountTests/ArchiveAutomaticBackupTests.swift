import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
enum TestContainerKeeper {
    private static var held: [ModelContainer] = []
    static func hold(_ container: ModelContainer) { held.append(container) }
}

@MainActor
struct ArchiveAutomaticBackupTests {
    private let fast = 1_000
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        // A ModelContext does not keep its container alive. Hold it for the test process, or
        // the first save or fetch runs against a released store and kills the test host.
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "auto-backup-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private func makeStore() -> (ArchiveBackupStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("auto-backup-\(UUID().uuidString)")
        return (ArchiveBackupStore(directory: directory, requiresEncryption: true), directory)
    }

    private func run(
        _ state: inout BackupState,
        _ context: ModelContext,
        _ defaults: UserDefaults,
        _ store: ArchiveBackupStore,
        at now: Date,
        enabled: Bool = true,
        writer: AutomaticBackupRunner.CandidateWriter = { try $0.writeCandidate($1) }
    ) -> AutomaticBackupOutcome {
        AutomaticBackupRunner.run(
            enabled: enabled, state: &state, context: context, defaults: defaults, store: store,
            passphrase: "pw", now: now, calendar: utc, iterations: fast, candidateWriter: writer
        )
    }

    // MARK: Policy (AC-032)

    @Test func policyDecisions() {
        var state = BackupState()
        #expect(BackupPolicy.decision(enabled: false, state: state, now: base) == .notEnabled)
        #expect(BackupPolicy.decision(enabled: true, state: state, now: base) == .noChanges)
        state.markChanged()
        #expect(BackupPolicy.decision(enabled: true, state: state, now: base) == .backUpNow)
        state.lastSuccessAt = base
        let limit = base.addingTimeInterval(24 * 3600)
        #expect(BackupPolicy.decision(enabled: true, state: state, now: base.addingTimeInterval(3600)) == .waitUntil(limit))
        #expect(BackupPolicy.decision(enabled: true, state: state, now: limit.addingTimeInterval(-1)) == .waitUntil(limit))
        #expect(BackupPolicy.decision(enabled: true, state: state, now: limit) == .backUpNow)
    }

    @Test func aFailureBacksOffButDoesNotConsumeTheDailyLimit() {
        var state = BackupState()
        state.markChanged()
        state.lastFailureAt = base
        let retry = base.addingTimeInterval(BackupPolicy.retryBackoff)
        #expect(BackupPolicy.decision(enabled: true, state: state, now: base.addingTimeInterval(60)) == .waitUntil(retry))
        #expect(BackupPolicy.decision(enabled: true, state: state, now: retry) == .backUpNow)
    }

    @Test func changesCoalesceIntoOneBackupPerRollingDay() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = BackupState()

        context.insert(CategoryRecord(kindRawValue: "custom", name: "One"))
        try context.save()
        state.markChanged()
        guard case .backedUp = run(&state, context, defaults, store, at: base) else {
            Issue.record("first change should back up")
            return
        }
        #expect(try store.list().count == 1)

        for hours in [1.0, 5.0, 12.0] {
            context.insert(CategoryRecord(kindRawValue: "custom", name: "Change \(hours)"))
            try context.save()
            state.markChanged()
            let outcome = run(&state, context, defaults, store, at: base.addingTimeInterval(hours * 3600))
            #expect(outcome == .waiting(until: base.addingTimeInterval(24 * 3600)))
        }
        #expect(try store.list().count == 1)
        #expect(state.pendingChanges)

        guard case .backedUp = run(&state, context, defaults, store, at: base.addingTimeInterval(24 * 3600)) else {
            Issue.record("the pending snapshot should be written once the day is up")
            return
        }
        #expect(try store.list().count == 2)
        #expect(!state.pendingChanges)
        #expect(run(&state, context, defaults, store, at: base.addingTimeInterval(49 * 3600)) == .noChanges)
        #expect(try store.list().count == 2)
    }

    @Test func flaggedButUnchangedContentWritesNoDuplicate() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = BackupState()
        context.insert(CategoryRecord(kindRawValue: "custom", name: "One"))
        try context.save()
        state.markChanged()
        _ = run(&state, context, defaults, store, at: base)
        state.markChanged()
        #expect(run(&state, context, defaults, store, at: base.addingTimeInterval(25 * 3600)) == .unchanged)
        #expect(try store.list().count == 1)
        #expect(!state.pendingChanges)
    }

    @Test func disabledBackupDoesNothing() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = BackupState()
        state.markChanged()
        #expect(run(&state, context, defaults, store, at: base, enabled: false) == .notEnabled)
        #expect(try store.list().isEmpty)
    }

    // MARK: Candidate validation (AC-033)

    @Test func aCorruptCandidateIsNotPromotedAndKeepsTheLastGoodBackup() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = BackupState()
        context.insert(CategoryRecord(kindRawValue: "custom", name: "One"))
        try context.save()
        state.markChanged()
        _ = run(&state, context, defaults, store, at: base)
        let good = try store.list()
        let goodChecksum = state.lastContentChecksum
        #expect(good.count == 1)

        context.insert(CategoryRecord(kindRawValue: "custom", name: "Two"))
        try context.save()
        state.markChanged()
        let later = base.addingTimeInterval(25 * 3600)
        let outcome = run(&state, context, defaults, store, at: later) { store, data in
            try store.writeCandidate(data.prefix(data.count / 2))
        }
        guard case .failed = outcome else {
            Issue.record("a truncated candidate must fail validation")
            return
        }
        #expect(try store.list() == good)
        #expect(state.lastSuccessAt == base)
        #expect(state.lastContentChecksum == goodChecksum)
        #expect(state.pendingChanges)
        #expect(state.lastFailureAt == later)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".tmp") }
        #expect(leftovers.isEmpty)
        #expect(try context.fetch(FetchDescriptor<CategoryRecord>()).count == 2)

        // The failure did not use up the day: after the backoff the next attempt succeeds.
        let retry = later.addingTimeInterval(BackupPolicy.retryBackoff)
        guard case .backedUp = run(&state, context, defaults, store, at: retry) else {
            Issue.record("a retry after the backoff should succeed")
            return
        }
        #expect(try store.list().count == 2)
        #expect(state.lastFailureAt == nil)
    }

    @Test func aWriterThatThrowsLeavesEverythingAlone() throws {
        struct DiskFull: Error {}
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var state = BackupState()
        state.markChanged()
        let outcome = run(&state, context, defaults, store, at: base) { _, _ in throw DiskFull() }
        guard case .failed = outcome else {
            Issue.record("expected a failure")
            return
        }
        #expect(try store.list().isEmpty)
        #expect(state.lastSuccessAt == nil)
        #expect(state.pendingChanges)
        // Waiting out the backoff is enough; there is no tight retry loop.
        #expect(run(&state, context, defaults, store, at: base.addingTimeInterval(60)) == .waiting(until: base.addingTimeInterval(BackupPolicy.retryBackoff)))
    }

    // MARK: Retention (AC-034)

    private func utcDate(_ iso: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return try #require(formatter.date(from: iso))
    }

    private func files(_ stamps: [String]) throws -> [ArchiveBackupFile] {
        try stamps.map { stamp in
            let date = try utcDate(stamp)
            let name = ArchiveBackupStore.fileName(for: date)
            return ArchiveBackupFile(name: name, url: URL(fileURLWithPath: "/tmp/\(name)"), createdAt: date, byteSize: 1)
        }
    }

    @Test func retentionKeepsSevenDaysAndFourCompletedIsoWeeksAcrossTheYearBoundary() throws {
        // Now is Wednesday 2026-01-14 (ISO 2026-W03). Completed weeks: 2026-W02, 2026-W01,
        // 2025-W52, 2025-W51. 30 December 2025 is in 2026-W01, not 2025.
        let all = try files([
            "2025-12-10T10:00:00Z", // 2025-W50: outside every role
            "2025-12-16T10:00:00Z", // 2025-W51, not the week's latest
            "2025-12-18T10:00:00Z", // 2025-W51 latest: weekly role
            "2025-12-24T10:00:00Z", // 2025-W52 latest: weekly role
            "2025-12-30T10:00:00Z", // 2026-W01, daily role (7th newest day)
            "2026-01-02T10:00:00Z", // 2026-W01 latest: weekly role and daily role
            "2026-01-06T10:00:00Z", // daily role
            "2026-01-09T10:00:00Z", // 2026-W02 latest: weekly role and daily role
            "2026-01-12T10:00:00Z",
            "2026-01-13T10:00:00Z",
            "2026-01-14T09:00:00Z"
        ])
        let keep = BackupRetention.namesToKeep(all, now: try utcDate("2026-01-14T12:00:00Z"), calendar: utc)
        let kept = Set(all.filter { keep.contains($0.name) }.map { $0.createdAt })
        let expected = Set(try [
            "2025-12-18T10:00:00Z", "2025-12-24T10:00:00Z", "2025-12-30T10:00:00Z",
            "2026-01-02T10:00:00Z", "2026-01-06T10:00:00Z", "2026-01-09T10:00:00Z",
            "2026-01-12T10:00:00Z", "2026-01-13T10:00:00Z", "2026-01-14T09:00:00Z"
        ].map(utcDate))
        #expect(kept == expected)
    }

    @Test func dailyRoleKeepsOnlyTheLatestSnapshotOfEachDay() throws {
        let all = try files(["2026-03-02T08:00:00Z", "2026-03-02T20:00:00Z", "2026-03-03T08:00:00Z"])
        let keep = BackupRetention.namesToKeep(all, now: try utcDate("2026-03-03T12:00:00Z"), calendar: utc)
        #expect(keep.count == 2)
        #expect(!keep.contains(all[0].name))
    }

    @Test func aSnapshotOlderThanSevenDaysAndOutsideTheFourWeeksExpires() throws {
        // Now is Wednesday 2026-01-21 (ISO 2026-W04). Seven newest days: 15 to 21 January.
        // 8 January is 2026-W02, a completed week within the four most recent (W03, W02, W01,
        // 2025-W52), so it is kept by the weekly role. 1 December is outside both.
        var stamps = (15...21).map { "2026-01-\($0)T10:00:00Z" }
        stamps.append("2026-01-08T10:00:00Z")
        stamps.append("2025-12-01T10:00:00Z")
        let all = try files(stamps)
        let keep = BackupRetention.namesToKeep(all, now: try utcDate("2026-01-21T12:00:00Z"), calendar: utc)
        #expect(keep.count == 8)
        #expect(!keep.contains(all[8].name))
        #expect(keep.contains(all[7].name))
    }

    @Test func storeRetentionDeletesOnlyFilesOutsideEveryRole() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var stamps = ["2025-12-10T10:00:00Z", "2025-12-18T10:00:00Z"]
        stamps += (8...14).map { String(format: "2026-01-%02dT09:00:00Z", $0) }
        for stamp in stamps { try store.write(Data(stamp.utf8), at: try utcDate(stamp)) }
        let removed = try store.applyRetention(now: try utcDate("2026-01-14T12:00:00Z"), calendar: utc)
        #expect(removed == 1)
        let left = try store.list().map(\.createdAt)
        #expect(left.count == 8)
        #expect(!left.contains(try utcDate("2025-12-10T10:00:00Z")))
        #expect(left.contains(try utcDate("2025-12-18T10:00:00Z")))
    }
}

