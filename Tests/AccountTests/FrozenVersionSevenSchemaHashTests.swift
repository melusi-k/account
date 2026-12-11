import Foundation
import SwiftData
import Testing
@testable import Account

/// The entity hashes the frozen version 7 definitions produce, and a check that they stay put.
///
/// Unlike versions 3, 5 and 6, no published build carries version 7: the 0.2.709 run that would have
/// shipped it was cancelled before it tagged, and the release that did publish was built from the same
/// code but is not the evidence this file is pinned against. So the values below are what this
/// branch's own frozen definitions compute, recorded once and then held: they prove nothing about a
/// store in the wild, and they do lock the copies against a later edit, which is the failure this
/// file exists to catch. The policy doc says the same in its own words.
///
/// If one of these changes, a later edit reached a frozen copy. That is the moment to stop and look,
/// not to update the number.
@MainActor
struct FrozenVersionSevenSchemaHashTests {
    /// Filled from the first run of this test, then never edited again.
    private static let recordedEntityHashes: [String: String] = [:]

    private func writeFrozenVersionSevenStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV7.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        // Version 7 names version 6's frozen transaction copy, so that is the type to touch.
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV6.TransactionRecord>())
    }

    @Test func theFrozenVersionSevenSchemaProducesTheRecordedHashes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v7-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionSevenStore(at: storeURL)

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
                version 7's frozen hashes are not recorded yet. Paste these into \
                recordedEntityHashes and never edit them again:
                \(asSwift)
                """)
            return
        }

        #expect(
            Set(recorded.keys) == Set(Self.recordedEntityHashes.keys),
            "the frozen version 7 entity names are not the recorded ones: \(recorded.keys.sorted())"
        )
        for (entity, recordedHash) in Self.recordedEntityHashes {
            #expect(
                recorded[entity] == recordedHash,
                "the frozen \(entity) hash changed: an edit reached a version 7 copy"
            )
        }
    }

    /// The frozen version 7 entities are the shape version 7 shipped: the sixteen version 6 froze,
    /// plus the two review records version 7 introduced, and nothing else.
    @Test func theFrozenVersionSevenEntitiesAreTheShippedShape() throws {
        let schema = Schema(versionedSchema: AccountSchemaV7.self)
        #expect(schema.entities.count == 18, "version 7 listed eighteen entities")

        let explanation = try #require(schema.entities.first { $0.name == "ReviewExplanationRecord" })
        #expect(explanation.attributes.count == 9, "version 7 stored nine explanation properties")

        let review = try #require(schema.entities.first { $0.name == "CompletedReviewRecord" })
        #expect(review.attributes.count == 8, "version 7 stored eight completed-review properties")

        let transaction = try #require(schema.entities.first { $0.name == "TransactionRecord" })
        #expect(
            Set(transaction.attributes.map(\.name)).contains("linkedSavingsGoalID"),
            "version 7 already carried the savings goal link, so version 8 changes no existing shape"
        )
    }
}
