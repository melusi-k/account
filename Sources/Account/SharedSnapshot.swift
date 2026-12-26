import Foundation

/// The names-and-status snapshot shared with the widget extension and the Watch (product call:
/// App Groups). Widgets, Live Activities and the Watch show names and status only, never
/// amounts or notes, and a placeholder with a plain message whenever the group container is
/// unavailable, so a personal-team signing limit cannot break the app build (S5-C decision).

/// The quick action a widget may offer for one entry (AC-052). Pause and resume only:
/// reversible actions with no confirmation requirement, never destructive ones.
enum WidgetQuickAction: String, Codable, Equatable, Sendable {
    case pause
    case resume
}

/// One commitment as a widget may show it: a name, whether it is answered, and — since
/// AC-052 — the identity and pause state its quick action needs. Never amounts or notes.
struct SharedSnapshotEntry: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var isAnswered: Bool
    /// The source commitment behind this entry. Snapshots written before quick actions
    /// existed carry no identity; the widget treats those rows as view-only.
    var commitmentID: UUID?
    var isRecurring: Bool
    var isPaused: Bool

    init(
        id: UUID,
        name: String,
        isAnswered: Bool,
        commitmentID: UUID? = nil,
        isRecurring: Bool = false,
        isPaused: Bool = false
    ) {
        self.id = id
        self.name = name
        self.isAnswered = isAnswered
        self.commitmentID = commitmentID
        self.isRecurring = isRecurring
        self.isPaused = isPaused
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, isAnswered, commitmentID, isRecurring, isPaused
    }

    /// Decodes snapshots written before the quick-action fields existed: they stay
    /// view-only until the app republishes, never a decode failure.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isAnswered = try container.decode(Bool.self, forKey: .isAnswered)
        commitmentID = try container.decodeIfPresent(UUID.self, forKey: .commitmentID)
        isRecurring = try container.decodeIfPresent(Bool.self, forKey: .isRecurring) ?? false
        isPaused = try container.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
    }

    /// The one quick action this row may offer (AC-052): recurring entries only — paused
    /// ones resume, unpaused ones pause. Once-off entries and rows without a commitment
    /// identity stay view-only.
    var quickAction: WidgetQuickAction? {
        guard commitmentID != nil, isRecurring else { return nil }
        return isPaused ? .resume : .pause
    }
}

/// What the current accounting session looks like to an extension.
struct SharedAccountSnapshot: Codable, Equatable, Sendable {
    var periodLabel: String
    var isInProgress: Bool
    /// Whether the period's account is completed. A completed account is not an account that was
    /// never started: the widget shows its frozen rows and says "Completed" rather than "Not
    /// started", which is what a zero-entry in-progress snapshot used to look like.
    var isCompleted: Bool
    var answeredCount: Int
    var totalCount: Int
    var entries: [SharedSnapshotEntry]
    var generatedAt: Date
    /// #383: whether the extensions must hide names. It travels in the snapshot rather than in the
    /// group's defaults so the widget and the Watch read one answer, written by the app that knows
    /// the setting, instead of each of them guessing at it.
    var hidesNames: Bool

    var progressText: String { "\(answeredCount) of \(totalCount)" }

    /// The name a widget or the Watch may show for a row: the commitment's own name, or a
    /// placeholder when the person asked for names to be hidden on the lock screen (#383).
    func displayName(for entry: SharedSnapshotEntry) -> String {
        hidesNames ? "A commitment" : entry.name
    }

    init(
        periodLabel: String,
        isInProgress: Bool,
        isCompleted: Bool = false,
        answeredCount: Int,
        totalCount: Int,
        entries: [SharedSnapshotEntry],
        generatedAt: Date,
        hidesNames: Bool = false
    ) {
        self.periodLabel = periodLabel
        self.isInProgress = isInProgress
        self.isCompleted = isCompleted
        self.answeredCount = answeredCount
        self.totalCount = totalCount
        self.entries = entries
        self.generatedAt = generatedAt
        self.hidesNames = hidesNames
    }

    private enum CodingKeys: String, CodingKey {
        case periodLabel, isInProgress, isCompleted, answeredCount, totalCount, entries, generatedAt, hidesNames
    }

    /// Snapshots written before `isCompleted` existed decode as an in-progress or not-started
    /// snapshot, which is all the app could write then; the next publish carries the field.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        periodLabel = try container.decode(String.self, forKey: .periodLabel)
        isInProgress = try container.decode(Bool.self, forKey: .isInProgress)
        isCompleted = try container.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        answeredCount = try container.decode(Int.self, forKey: .answeredCount)
        totalCount = try container.decode(Int.self, forKey: .totalCount)
        entries = try container.decode([SharedSnapshotEntry].self, forKey: .entries)
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        // Snapshots written before the setting existed decode as "show names", which is what they
        // were written under; the next publish carries the person's actual answer.
        hidesNames = try container.decodeIfPresent(Bool.self, forKey: .hidesNames) ?? false
    }
}

/// Reads and writes the snapshot in the App Group container. Every failure is quiet and total:
/// the store reports unavailable and the extensions show their placeholder. The app itself
/// never depends on the group container, so a missing entitlement or a personal-team limit
/// degrades widgets and Watch, not the app.
struct SharedSnapshotStore: Sendable {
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
        let directory = fileURL.deletingLastPathComponent()
        // #383: the snapshot names the person's commitments, so it is protected like the store it
        // comes from, and the directory is made with the attribute in the same call rather than
        // created and then protected: on a fresh install this directory does not exist yet, and a
        // directory that is unprotected for even a moment is the window the issue is about. The
        // file write carries the class too, so the bytes are protected as they are written.
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: DataProtection.level]
        )
        DataProtection.protect(directory, fileManager: fileManager)
        let data = try JSONEncoder.snapshot.encode(snapshot)
        try data.write(to: fileURL, options: DataProtection.writeOptions)
        // Belt and braces for a file system that ignored the write option: the file is asked for
        // the class directly as well, which is also what a test can see on a Simulator.
        DataProtection.protect(fileURL, fileManager: fileManager)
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
