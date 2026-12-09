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
}
