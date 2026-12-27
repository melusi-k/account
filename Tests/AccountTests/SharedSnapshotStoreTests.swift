import Foundation
import Testing
@testable import Account

/// Tests for the App Group snapshot contract shared with the widgets and the Watch (S5-C2/C3):
/// round trip, staleness and quiet degradation when the container is unavailable.
struct SharedSnapshotStoreTests {
    private func makeDirectory() throws -> (URL, () -> Void) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapshot-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return (url, { try? FileManager.default.removeItem(at: url) })
    }

    private func makeSnapshot(generatedAt: Date) -> SharedAccountSnapshot {
        SharedAccountSnapshot(
            periodLabel: "December account",
            isInProgress: true,
            answeredCount: 2,
            totalCount: 5,
            entries: [
                SharedSnapshotEntry(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!, name: "Rent", isAnswered: true),
                SharedSnapshotEntry(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!, name: "Water", isAnswered: false)
            ],
            generatedAt: generatedAt
        )
    }

    @Test func snapshotRoundTripsThroughTheStore() throws {
        let (directory, cleanup) = try makeDirectory()
        defer { cleanup() }
        let store = SharedSnapshotStore(directory: directory)
        let snapshot = makeSnapshot(generatedAt: Date(timeIntervalSince1970: 1_760_000_000))
        try store.write(snapshot)
        #expect(store.read() == snapshot)
    }

    @Test func progressTextIsCountOfTotal() {
        #expect(makeSnapshot(generatedAt: .now).progressText == "2 of 5")
    }

    @Test func missingFileReadsAsUnavailable() throws {
        let (directory, cleanup) = try makeDirectory()
        defer { cleanup() }
        let store = SharedSnapshotStore(directory: directory)
        #expect(store.read() == nil)
    }

    @Test func corruptFileReadsAsUnavailable() throws {
        let (directory, cleanup) = try makeDirectory()
        defer { cleanup() }
        let store = SharedSnapshotStore(directory: directory)
        try Data("junk".utf8).write(to: directory.appendingPathComponent(SharedSnapshotStore.fileName))
        #expect(store.read() == nil)
    }

    @Test func storeWithoutGroupContainerIsUnavailableAndDoesNotThrow() throws {
        // An unknown group identifier yields no container, which is exactly what a
        // personal-team signing limit looks like at runtime: the store stays quiet.
        let store = SharedSnapshotStore(groupIdentifier: "group.invalid.\(UUID().uuidString)")
        #expect(store.isAvailable == false)
        #expect(store.read() == nil)
        #expect(throws: SharedSnapshotError.groupContainerUnavailable) {
            try store.write(makeSnapshot(generatedAt: .now))
        }
    }

    @Test func stalenessUsesTheSnapshotAge() {
        let now = Date()
        let fresh = makeSnapshot(generatedAt: now.addingTimeInterval(-60))
        let old = makeSnapshot(generatedAt: now.addingTimeInterval(-7 * 3600))
        #expect(SharedSnapshotStore.isStale(fresh, now: now) == false)
        #expect(SharedSnapshotStore.isStale(old, now: now))
    }

    @Test func snapshotsWrittenBeforeQuickActionsStillDecode() throws {
        // AC-052 added commitmentID/isRecurring/isPaused. A snapshot written before that
        // must still decode: its rows stay view-only until the app republishes.
        let legacy = """
            {"id":"00000000-0000-0000-0000-0000000000A1","name":"Rent","isAnswered":true}
            """
        let entry = try JSONDecoder.snapshot.decode(SharedSnapshotEntry.self, from: Data(legacy.utf8))
        #expect(entry.name == "Rent")
        #expect(entry.isAnswered)
        #expect(entry.commitmentID == nil)
        #expect(entry.isRecurring == false)
        #expect(entry.isPaused == false)
        #expect(entry.quickAction == nil)
    }

    @Test func quickActionFieldsRoundTrip() throws {
        let entry = SharedSnapshotEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!,
            name: "Gym",
            isAnswered: false,
            commitmentID: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!,
            isRecurring: true,
            isPaused: true
        )
        let data = try JSONEncoder.snapshot.encode(entry)
        let decoded = try JSONDecoder.snapshot.decode(SharedSnapshotEntry.self, from: data)
        #expect(decoded == entry)
        #expect(decoded.quickAction == .resume)
    }

    @Test func snapshotCarriesNamesAndStatusOnly() throws {
        // The contract the privacy call depends on: the encoded snapshot has no amount, note
        // or currency fields at all.
        let data = try JSONEncoder.snapshot.encode(makeSnapshot(generatedAt: .now))
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("amount") == false)
        #expect(json.contains("note") == false)
        #expect(json.contains("currency") == false)
    }

    // MARK: - #383: what the snapshot may show, and how it is protected

    /// Records what the store asks the file system for.
    ///
    /// The protection attribute itself is not reported on the Simulator, so a test that read it back
    /// would pass on a device and fail in CI. What can be checked everywhere is that the store asks
    /// for it, and asks for it in the same call that creates the directory.
    private final class RecordingFileManager: FileManager {
        private(set) var createdDirectories: [(URL, [FileAttributeKey: Any])] = []
        private(set) var attributeRequests: [(String, [FileAttributeKey: Any])] = []

        override func createDirectory(
            at url: URL,
            withIntermediateDirectories createIntermediates: Bool,
            attributes: [FileAttributeKey: Any]? = nil
        ) throws {
            createdDirectories.append((url, attributes ?? [:]))
            try super.createDirectory(at: url, withIntermediateDirectories: createIntermediates, attributes: attributes)
        }

        override func setAttributes(_ attributes: [FileAttributeKey: Any], ofItemAtPath path: String) throws {
            attributeRequests.append((path, attributes))
            try super.setAttributes(attributes, ofItemAtPath: path)
        }
    }

    @Test func theSnapshotDirectoryIsProtectedAsItIsCreated() throws {
        // The fresh-install case: nothing exists, so the first publish makes the directory. The
        // attribute has to arrive with the creation, not in a pass afterwards, which is the window
        // #383 is about.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapshot-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileManager = RecordingFileManager()
        let store = SharedSnapshotStore(directory: root)
        try store.write(makeSnapshot(generatedAt: .now), fileManager: fileManager)

        let creation = try #require(fileManager.createdDirectories.first { $0.0.path == root.path })
        #expect(creation.1[.protectionKey] as? FileProtectionType == DataProtection.level)

        // The file is asked for the same class once it is written.
        let filePath = root.appendingPathComponent(SharedSnapshotStore.fileName).path
        let request = try #require(fileManager.attributeRequests.first { $0.0 == filePath })
        #expect(request.1[.protectionKey] as? FileProtectionType == DataProtection.level)
    }

    @Test func theSnapshotWriteCarriesTheProtectionClass() {
        // The write itself carries the class, so the bytes are protected as they are written.
        #expect(DataProtection.writeOptions.contains(.completeFileProtectionUntilFirstUserAuthentication))
        #expect(DataProtection.level == .completeUntilFirstUserAuthentication)
    }

    @Test func hiddenNamesReplaceTheRowNameWithAPlaceholder() {
        let entry = SharedSnapshotEntry(id: UUID(), name: "Rent", isAnswered: false)
        var snapshot = makeSnapshot(generatedAt: .now)
        snapshot.hidesNames = false
        #expect(snapshot.displayName(for: entry) == "Rent")
        snapshot.hidesNames = true
        #expect(snapshot.displayName(for: entry) == "A commitment")
    }

    @Test func aSnapshotWrittenBeforeTheSettingExistedDecodesAsShowingNames() throws {
        // The field is new, so an older file has no `hidesNames`. It must decode, and it must not
        // claim names were hidden when nothing hid them.
        let legacy = """
        {"periodLabel":"December account","isInProgress":true,"isCompleted":false,"answeredCount":1,
         "totalCount":2,"entries":[],"generatedAt":1760000000}
        """
        let snapshot = try JSONDecoder.snapshot.decode(SharedAccountSnapshot.self, from: Data(legacy.utf8))
        #expect(snapshot.hidesNames == false)
        #expect(snapshot.periodLabel == "December account")
    }
}
