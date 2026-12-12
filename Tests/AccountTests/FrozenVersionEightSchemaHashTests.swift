import Foundation
import SwiftData
import Testing
@testable import Account

/// The entity hashes the frozen version 8 definitions produce, and a check that they stay put.
///
/// No published build has written a version 8 store: the newest tag, v0.2.709, is on version 7, and
/// version 8 first appeared on main with FIN-11's savings screen. So unlike version 6, whose numbers
/// describe a store a released build wrote, these values are this branch's own, captured before any
/// build ships version 8. They prove nothing about a store in the wild; they do lock the copies
/// against a later edit, which is the failure this file exists to catch. If one of them changes, a
/// later edit reached a frozen copy: that is the moment to stop and look, not to update the number.
@MainActor
struct FrozenVersionEightSchemaHashTests {
    /// Recorded from the first run of this test and never edited again.
    private static let recordedEntityHashes: [String: String] = [:]

    private func writeFrozenVersionEightStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV8.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        // Version 8 names version 6's and version 7's frozen copies for eighteen entities, so the
        // one type to touch is the copy version 8 holds itself.
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV8.SavingsGoalRecord>())
    }

    @Test func theFrozenVersionEightSchemaProducesTheRecordedHashes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v8-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionEightStore(at: storeURL)

        let metadata = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let hashes = try #require(
            metadata["NSStoreModelVersionHashes"] as? [String: Data],
            "the store records no entity hashes"
        )
        let recorded = hashes.mapValues { $0.base64EncodedString() }
        let asSwift = recorded.keys.sorted()
            .map { "        \"\($0)\": \"\(recorded[$0] ?? "")\"," }
            .joined(separator: "\n")

        guard !Self.recordedEntityHashes.isEmpty else {
            Issue.record("""
                version 8's frozen hashes are not recorded yet. Paste these into \
                recordedEntityHashes and never edit them again:
                \(asSwift)
                """)
            return
        }

        #expect(
            Set(recorded.keys) == Set(Self.recordedEntityHashes.keys),
            "the frozen version 8 entity names are not the recorded ones: \(recorded.keys.sorted())"
        )
        for (entity, recordedHash) in Self.recordedEntityHashes {
            #expect(
                recorded[entity] == recordedHash,
                "the frozen \(entity) hash changed: an edit reached a version 8 copy"
            )
        }
    }

    /// The frozen version 8 entities are the shape version 8 shipped: the eighteen version 7 froze,
    /// plus the savings goal record version 8 introduced, and nothing else.
    @Test func theFrozenVersionEightEntitiesAreTheShippedShape() throws {
        let schema = Schema(versionedSchema: AccountSchemaV8.self)
        #expect(schema.entities.count == 19, "version 8 listed nineteen entities")

        let goal = try #require(schema.entities.first { $0.name == "SavingsGoalRecord" })
        #expect(goal.attributes.count == 8, "version 8 stored eight savings goal properties")

        #expect(
            schema.entities.first { $0.name == "RolloverEventRecord" } == nil,
            "the rollover event belongs to version 9, so version 8 must not carry it"
        )
    }
}
