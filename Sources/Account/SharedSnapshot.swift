import Foundation

/// The names-and-status snapshot shared with the widget extension and the Watch (product call:
/// App Groups). Widgets, Live Activities and the Watch show names and status only, never
/// amounts or notes, and a placeholder with a plain message whenever the group container is
/// unavailable, so a personal-team signing limit cannot break the app build (S5-C decision).

/// One commitment as a widget may show it: a name and whether it is answered. Nothing else
/// leaves the app container.
struct SharedSnapshotEntry: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var isAnswered: Bool
}

/// What the current accounting session looks like to an extension.
struct SharedAccountSnapshot: Codable, Equatable, Sendable {
    var periodLabel: String
    var isInProgress: Bool
    var answeredCount: Int
    var totalCount: Int
    var entries: [SharedSnapshotEntry]
    var generatedAt: Date

    var progressText: String { "\(answeredCount) of \(totalCount)" }
}

/// Reads and writes the snapshot in the App Group container. Every failure is quiet and total:
/// the store reports unavailable and the extensions show their placeholder. The app itself
/// never depends on the group container, so a missing entitlement or a personal-team limit
/// degrades widgets and Watch, not the app.
struct SharedSnapshotStore {
    static let appGroupIdentifier = "group.com.melusi.account"
    static let fileName = "account-widget-snapshot.json"

    let fileURL: URL?

    init(fileManager: FileManager = .default, groupIdentifier: String = SharedSnapshotStore.appGroupIdentifier) {
        fileURL = fileManager
            .containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)?
            .appendingPathComponent(SharedSnapshotStore.fileName)
    }

    /// For tests: point the store at any directory.
    init(directory: URL) {
        fileURL = directory.appendingPathComponent(Self.fileName)
    }

    var isAvailable: Bool { fileURL != nil }

    func write(_ snapshot: SharedAccountSnapshot, fileManager: FileManager = .default) throws {
        let fileURL = try requireFileURL()
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder.snapshot.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    func read() -> SharedAccountSnapshot? {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder.snapshot.decode(SharedAccountSnapshot.self, from: data)
        else { return nil }
        return snapshot
    }

    /// The group container exists but the snapshot is older than this: the extension labels it
    /// as stale rather than presenting it as current.
    static func isStale(_ snapshot: SharedAccountSnapshot, now: Date, maxAge: TimeInterval = 6 * 3600) -> Bool {
        now.timeIntervalSince(snapshot.generatedAt) > maxAge
    }

    private func requireFileURL() throws -> URL {
        guard let fileURL else { throw SharedSnapshotError.groupContainerUnavailable }
        return fileURL
    }
}

enum SharedSnapshotError: Error, Equatable {
    case groupContainerUnavailable
}

extension JSONEncoder {
    static var snapshot: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }
}

extension JSONDecoder {
    static var snapshot: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
