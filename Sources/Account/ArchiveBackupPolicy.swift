import Foundation
import SwiftData

/// What the automatic backup remembers between runs (Decision 93). Only a success consumes the
/// daily limit. `pendingChanges` is set whenever local account data changes.
struct BackupState: Codable, Equatable, Sendable {
    var pendingChanges = false
    var lastSuccessAt: Date?
    var lastFailureAt: Date?
    /// Checksum of the last successful backup's content (creation time excluded), so a run with
    /// nothing new to say does not write a duplicate.
    var lastContentChecksum: String?

    mutating func markChanged() { pendingChanges = true }
}

enum BackupDecision: Equatable, Sendable {
    case backUpNow
    case notEnabled
    case noChanges
    case waitUntil(Date)
}

enum BackupPolicy {
    /// At most one successful automatic backup in any rolling 24 hours.
    static let minimumInterval: TimeInterval = 24 * 60 * 60
    /// After a failed attempt, wait before trying again, so there is no tight retry loop. A
    /// failure never consumes the daily limit.
    static let retryBackoff: TimeInterval = 15 * 60

    static func decision(enabled: Bool, state: BackupState, now: Date) -> BackupDecision {
        guard enabled else { return .notEnabled }
        guard state.pendingChanges else { return .noChanges }
        var earliest = now
        if let success = state.lastSuccessAt {
            earliest = max(earliest, success.addingTimeInterval(minimumInterval))
        }
        if let failure = state.lastFailureAt {
            earliest = max(earliest, failure.addingTimeInterval(retryBackoff))
        }
        return earliest > now ? .waitUntil(earliest) : .backUpNow
    }
}

/// Retention (Decision 93): the seven most recent days that have a successful snapshot, keeping
/// each day's latest, plus the latest snapshot of each of the four most recent completed ISO
/// weeks. A snapshot with both roles is one file. Weeks use ISO week-year, so 30 December 2025
/// and 2 January 2026 are in the same week (2026-W01).
enum BackupRetention {
    static let dailyCount = 7
    static let weeklyCount = 4

    static func namesToKeep(_ files: [ArchiveBackupFile], now: Date, calendar inputCalendar: Calendar) -> Set<String> {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = inputCalendar.timeZone
        let newestFirst = files.sorted { ($0.createdAt, $0.name) > ($1.createdAt, $1.name) }
        var keep: Set<String> = []

        var seenDays: Set<DateComponents> = []
        for file in newestFirst {
            let day = calendar.dateComponents([.year, .month, .day], from: file.createdAt)
            if seenDays.insert(day).inserted, seenDays.count <= dailyCount {
                keep.insert(file.name)
            }
        }

        guard let thisWeekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return keep }
        var wantedWeeks: Set<DateComponents> = []
        for offset in 1...weeklyCount {
            guard let date = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeekStart) else { continue }
            wantedWeeks.insert(calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date))
        }
        var takenWeeks: Set<DateComponents> = []
        for file in newestFirst {
            let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: file.createdAt)
            if wantedWeeks.contains(week), takenWeeks.insert(week).inserted {
                keep.insert(file.name)
            }
        }
        return keep
    }
}

extension ArchiveCodec {
    /// Checksum of what an archive says, ignoring when and by which build it was made.
    static func contentChecksum(of payload: ArchivePayload) throws -> String {
        var copy = payload
        copy.createdAt = Date(timeIntervalSinceReferenceDate: 0)
        copy.appVersion = nil
        return try checksum(of: copy)
    }
}

enum AutomaticBackupOutcome: Equatable, Sendable {
    case backedUp(ArchiveBackupFile)
    case notEnabled
    case noChanges
    case waiting(until: Date)
    /// Changes were flagged but the content matches the last successful backup.
    case unchanged
    case failed(String)
}

enum AutomaticBackupRunner {
    typealias CandidateWriter = (ArchiveBackupStore, Data) throws -> URL

    /// Diagnostic breadcrumb on stderr so a CI log shows the last stage reached. No behaviour change.
    private static func stage(_ name: String) {
        FileHandle.standardError.write(Data("[backup-stage] \(name)\n".utf8))
    }

    /// One automatic backup attempt. The candidate is validated by opening it again exactly as
    /// a restore would, and promoted only if it matches what was exported. Any failure discards
    /// the candidate, leaves every earlier backup and all local data alone, and records the
    /// failure without consuming the daily limit.
    @MainActor
    static func run(
        enabled: Bool,
        state: inout BackupState,
        context: ModelContext,
        defaults: UserDefaults,
        store: ArchiveBackupStore,
        passphrase: String,
        withRecoveryKey: Bool = false,
        appVersion: String? = nil,
        now: Date = .now,
        calendar: Calendar = Calendar(identifier: .iso8601),
        iterations: Int = ArchiveEncryption.defaultIterations,
        candidateWriter: CandidateWriter = { try $0.writeCandidate($1) }
    ) -> AutomaticBackupOutcome {
        switch BackupPolicy.decision(enabled: enabled, state: state, now: now) {
        case .notEnabled: return .notEnabled
        case .noChanges: return .noChanges
        case .waitUntil(let date): return .waiting(until: date)
        case .backUpNow: break
        }
        var candidate: URL?
        Self.stage("begin")
        do {
            let payload = try ArchiveExporter.export(from: context, defaults: defaults, appVersion: appVersion, now: now)
            Self.stage("exported")
            let checksum = try ArchiveCodec.contentChecksum(of: payload)
            Self.stage("checksummed")
            if checksum == state.lastContentChecksum {
                state.pendingChanges = false
                return .unchanged
            }
            let sealed = try ArchiveEncryption.seal(
                try ArchiveCodec.encode(payload), passphrase: passphrase,
                withRecoveryKey: withRecoveryKey, iterations: iterations
            )
            Self.stage("sealed")
            let url = try candidateWriter(store, sealed.data)
            Self.stage("candidate written")
            candidate = url
            let written = try Data(contentsOf: url)
            let reopened = try ArchiveBackupService.openArchive(written, secret: .passphrase(passphrase))
            Self.stage("reopened")
            guard reopened == payload else { throw ArchiveError.checksumMismatch }
            let file = try store.promote(url, at: now)
            candidate = nil
            Self.stage("promoted")
            state.pendingChanges = false
            state.lastSuccessAt = now
            state.lastFailureAt = nil
            state.lastContentChecksum = checksum
            // Retention failing must not undo a good backup.
            _ = try? store.applyRetention(now: now, calendar: calendar)
            return .backedUp(file)
        } catch {
            if let candidate { store.discardCandidate(candidate) }
            state.lastFailureAt = now
            Self.stage("failed: \(error)")
            return .failed(String(describing: error))
        }
    }
}
