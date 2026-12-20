import Foundation
import SwiftData

/// How a backup file is protected. Choosing `.none` is always explicit.
enum ArchiveProtection: Equatable, Sendable {
    case encrypted(passphrase: String, withRecoveryKey: Bool)
    case none
}

/// The secret a restore uses to open an encrypted archive.
enum ArchiveSecret: Equatable, Sendable {
    case passphrase(String)
    case recoveryKey(String)
}

struct ArchiveBackupFile: Equatable, Sendable, Identifiable {
    var name: String
    var url: URL
    var createdAt: Date
    var byteSize: Int
    var id: String { name }
}

/// A folder of backup files. The iCloud backup is this store pointed at the app's iCloud
/// Drive folder (Decision 32); tests point it at a temporary folder. `requiresEncryption`
/// makes the service refuse an unencrypted write, which is how the iCloud copy is held to
/// encrypted-only. Nothing here ever deletes a file except `prune`, and prune keeps the newest.
struct ArchiveBackupStore {
    static let fileExtension = "accountarchive"

    let directory: URL
    let requiresEncryption: Bool

    init(directory: URL, requiresEncryption: Bool) {
        self.directory = directory
        self.requiresEncryption = requiresEncryption
    }

    /// The app's iCloud Drive backup folder, or nil when iCloud Drive is off, the user is
    /// signed out, or the build has no iCloud entitlement (a sideloaded build usually has none).
    /// Call it off the main thread: the first lookup can block.
    static func iCloudDirectory(fileManager: FileManager = .default) -> URL? {
        fileManager.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Backups", isDirectory: true)
    }

    static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "account-backup-\(formatter.string(from: date)).\(fileExtension)"
    }

    private static func date(fromFileName name: String) -> Date? {
        let prefix = "account-backup-"
        let suffix = ".\(fileExtension)"
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let stamp = String(name.dropFirst(prefix.count).dropLast(suffix.count))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.date(from: stamp)
    }

    /// Writes atomically. A second write in the same second gets a numbered name rather than
    /// replacing the earlier file.
    @discardableResult
    func write(_ data: Data, at date: Date, fileManager: FileManager = .default) throws -> ArchiveBackupFile {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = Self.fileName(for: date)
        var name = base
        var counter = 1
        while fileManager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            counter += 1
            name = base.replacingOccurrences(of: ".\(Self.fileExtension)", with: "-\(counter).\(Self.fileExtension)")
        }
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return ArchiveBackupFile(name: name, url: url, createdAt: date, byteSize: data.count)
    }

    /// Newest first. Files that are not backups are ignored.
    func list(fileManager: FileManager = .default) throws -> [ArchiveBackupFile] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        let urls = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        var files: [ArchiveBackupFile] = []
        for url in urls {
            guard let created = Self.date(fromFileName: Self.baseName(of: url.lastPathComponent)) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            files.append(ArchiveBackupFile(name: url.lastPathComponent, url: url, createdAt: created, byteSize: size))
        }
        return files.sorted { ($0.createdAt, $0.name) > ($1.createdAt, $1.name) }
    }

    /// "account-backup-20260101-120000-2.accountarchive" -> "account-backup-20260101-120000.accountarchive"
    private static func baseName(of name: String) -> String {
        let suffix = ".\(fileExtension)"
        guard name.hasSuffix(suffix) else { return name }
        let stem = String(name.dropLast(suffix.count))
        let parts = stem.split(separator: "-", omittingEmptySubsequences: false)
        // account, backup, yyyyMMdd, HHmmss, optional counter
        guard parts.count == 5, Int(parts[4]) != nil else { return name }
        return parts[0..<4].joined(separator: "-") + suffix
    }

    // MARK: Candidates (Decision 93)

    /// A candidate is built beside the real backups under a name `list()` ignores, validated, and
    /// only then promoted by a rename. The last known-good backup is never touched until then.
    func writeCandidate(_ data: Data, fileManager: FileManager = .default) throws -> URL {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(".candidate-\(UUID().uuidString).tmp")
        try data.write(to: url, options: .atomic)
        return url
    }

    func discardCandidate(_ url: URL, fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: url)
    }

    /// Moves a validated candidate to its final timestamped name.
    @discardableResult
    func promote(_ candidate: URL, at date: Date, fileManager: FileManager = .default) throws -> ArchiveBackupFile {
        let base = Self.fileName(for: date)
        var name = base
        var counter = 1
        while fileManager.fileExists(atPath: directory.appendingPathComponent(name).path) {
            counter += 1
            name = base.replacingOccurrences(of: ".\(Self.fileExtension)", with: "-\(counter).\(Self.fileExtension)")
        }
        let url = directory.appendingPathComponent(name)
        try fileManager.moveItem(at: candidate, to: url)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ArchiveBackupFile(name: name, url: url, createdAt: date, byteSize: size)
    }

    /// Deletes backups that fall outside every retention role. Returns how many were removed.
    @discardableResult
    func applyRetention(now: Date, calendar: Calendar, fileManager: FileManager = .default) throws -> Int {
        let files = try list(fileManager: fileManager)
        let keep = BackupRetention.namesToKeep(files, now: now, calendar: calendar)
        var removed = 0
        for file in files where !keep.contains(file.name) {
            try fileManager.removeItem(at: file.url)
            removed += 1
        }
        return removed
    }

    func read(_ file: ArchiveBackupFile) throws -> Data {
        try Data(contentsOf: file.url)
    }

    /// Deletes all but the newest `count` backups. Returns how many were removed.
    @discardableResult
    func prune(keeping count: Int, fileManager: FileManager = .default) throws -> Int {
        guard count >= 1 else { return 0 }
        let files = try list(fileManager: fileManager)
        let doomed = files.dropFirst(count)
        for file in doomed { try fileManager.removeItem(at: file.url) }
        return doomed.count
    }
}

struct ArchiveBackupResult: Equatable, Sendable {
    var file: ArchiveBackupFile
    /// Shown once. Not stored anywhere.
    var recoveryKey: String?
}

enum ArchiveRestoreMode: Equatable, Sendable {
    case replace
    case merge(choices: [UUID: ArchiveConflictChoice], settings: ArchiveSettingsChoice)
}

enum ArchiveRestoreOutcome: Equatable, Sendable {
    case replaced(ArchiveRestoreSummary)
    case merged(ArchiveMergeSummary)
}

/// Create and restore, joining the exporter, codec, encryption, importer and a backup store.
enum ArchiveBackupService {
    @MainActor
    static func createBackup(
        from context: ModelContext,
        defaults: UserDefaults,
        store: ArchiveBackupStore,
        protection: ArchiveProtection,
        appVersion: String? = nil,
        now: Date = .now,
        iterations: Int = ArchiveEncryption.defaultIterations
    ) throws -> ArchiveBackupResult {
        if store.requiresEncryption, protection == .none { throw ArchiveError.encryptionRequired }
        let payload = try ArchiveExporter.export(from: context, defaults: defaults, appVersion: appVersion, now: now)
        let plain = try ArchiveCodec.encode(payload)
        switch protection {
        case .none:
            return ArchiveBackupResult(file: try store.write(plain, at: now), recoveryKey: nil)
        case let .encrypted(passphrase, withRecoveryKey):
            let sealed = try ArchiveEncryption.seal(
                plain, passphrase: passphrase, withRecoveryKey: withRecoveryKey, iterations: iterations
            )
            return ArchiveBackupResult(file: try store.write(sealed.data, at: now), recoveryKey: sealed.recoveryKey)
        }
    }

    /// Opens, verifies and validates an archive file. An encrypted file needs a secret; a plain
    /// file refuses one, so a typo cannot silently look like success.
    static func openArchive(_ data: Data, secret: ArchiveSecret?) throws -> ArchivePayload {
        if ArchiveEncryption.isEncrypted(data) {
            guard let secret else { throw ArchiveError.encryptedNeedsSecret }
            let plain: Data
            switch secret {
            case .passphrase(let value): plain = try ArchiveEncryption.open(data, passphrase: value)
            case .recoveryKey(let value): plain = try ArchiveEncryption.open(data, recoveryKey: value)
            }
            return try ArchiveCodec.decode(plain)
        }
        guard secret == nil else { throw ArchiveError.secretNotAccepted }
        return try ArchiveCodec.decode(data)
    }

    /// Restores. `safetyBackup` runs after the archive has been opened and checked and before
    /// any change. It is required for Replace (a missing one throws `safetyBackupRequired`) so a
    /// Replace is always preceded by a copy of what it overwrites; if it throws, nothing changes.
    @MainActor
    static func restore(
        _ data: Data,
        secret: ArchiveSecret?,
        mode: ArchiveRestoreMode,
        into context: ModelContext,
        defaults: UserDefaults,
        safetyBackup: (() throws -> Void)? = nil
    ) throws -> ArchiveRestoreOutcome {
        let payload = try openArchive(data, secret: secret)
        let outcome: ArchiveRestoreOutcome
        switch mode {
        case .replace:
            // A Replace cannot be undone, so it never runs without a recoverable safety copy.
            guard let safetyBackup else { throw ArchiveError.safetyBackupRequired }
            try safetyBackup()
            outcome = .replaced(try ArchiveImporter.replace(payload, into: context, defaults: defaults))
        case let .merge(choices, settings):
            try safetyBackup?()
            outcome = .merged(try ArchiveImporter.merge(payload, into: context, defaults: defaults, choices: choices, settings: settings))
        }
        // #197: a restore explains a file that starts late or looks empty, because a person may have
        // restored before doing the walkthrough. It is recorded as a marker, not a measurement, and
        // only while logging is on.
        WalkthroughTimingsLog.mark(WalkthroughSignposts.Marker.restore)
        return outcome
    }

    /// Opens the file and reports what a merge would do, changing nothing.
    @MainActor
    static func previewMerge(
        _ data: Data,
        secret: ArchiveSecret?,
        into context: ModelContext
    ) throws -> ArchiveMergeSummary {
        try ArchiveImporter.previewMerge(try openArchive(data, secret: secret), into: context)
    }
}
