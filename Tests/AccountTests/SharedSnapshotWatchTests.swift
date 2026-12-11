import Foundation
import SwiftData
import Testing
@testable import Account

/// The Watch is handed the snapshot over WCSession and keeps it in its own memory; it never reads
/// the App Group container. Before this, the publisher returned at its availability guard, so a
/// build whose signing cannot grant App Groups sent the Watch nothing at all.
@MainActor
struct SharedSnapshotWatchTests {
    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "snapshot-watch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func anUnavailableContainerStillReachesTheWatch() throws {
        let container = try makeContainer()
        let store = SharedSnapshotStore(groupIdentifier: "group.invalid.\(UUID().uuidString)")
        var delivered: [SharedAccountSnapshot] = []

        SharedSnapshotPublisher.publish(
            in: container.mainContext,
            accountingDay: 1,
            store: store,
            sendToWatch: { delivered.append($0) }
        )

        #expect(store.isAvailable == false, "this container cannot exist, which is the case a free signing profile gives")
        #expect(delivered.count == 1, "the Watch does not read the container, so it is sent the snapshot anyway")
    }

    @Test func anAvailableContainerWritesTheFileAndStillReachesTheWatch() throws {
        let container = try makeContainer()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SharedSnapshotStore(directory: directory)
        var delivered: [SharedAccountSnapshot] = []

        SharedSnapshotPublisher.publish(
            in: container.mainContext,
            accountingDay: 1,
            store: store,
            sendToWatch: { delivered.append($0) }
        )

        #expect(store.read() != nil, "the file the widget reads is still written when a container exists")
        #expect(delivered.count == 1)
    }
}
