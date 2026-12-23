import Foundation
import SwiftData
import Testing
@testable import Account

/// The entity hashes the frozen version 13 definitions produce, and a check that they stay put.
///
/// Version 13 is the schema that gave a financial category its colour token, symbol and summary, and it
/// shipped, so these values describe a shape that exists in the wild. They are captured from this
/// test's own first run and then never edited again. If one changes, an edit reached a frozen copy -
/// that is the moment to stop and look, not to update the number.
@MainActor
struct FrozenVersionThirteenSchemaHashTests {
    /// Recorded from the first run of this test and never edited again.
    private static let recordedEntityHashes: [String: String] = [:]

    private func writeFrozenVersionThirteenStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV13.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        // Version 13 names version 12's frozen copies for twenty-four of its twenty-five entities, so
        // the type to touch is the one copy version 13 holds itself: the category, which gained its
        // presentation fields at this version.
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV13.FinancialCategoryRecord>())
    }

    @Test func theFrozenVersionThirteenSchemaProducesTheRecordedHashes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v13-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionThirteenStore(at: storeURL)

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
                version 13's frozen hashes are not recorded yet. Paste these into \
                recordedEntityHashes and never edit them again:
                \(asSwift)
                """)
            return
        }

        #expect(
            Set(recorded.keys) == Set(Self.recordedEntityHashes.keys),
            "the frozen version 13 entity names are not the recorded ones: \(recorded.keys.sorted())"
        )
        for (entity, recordedHash) in Self.recordedEntityHashes {
            #expect(
                recorded[entity] == recordedHash,
                "the frozen \(entity) hash changed: an edit reached a version 13 copy"
            )
        }
    }

    /// Version 13's category carries the presentation fields it introduced, and its completed snapshot
    /// is the shape from before the #89 frozen totals. That second part is the reason version 14 exists.
    @Test func theFrozenVersionThirteenEntitiesAreTheOnesVersionThirteenFroze() throws {
        let schema = Schema(versionedSchema: AccountSchemaV13.self)
        #expect(schema.entities.count == 25, "version 13 listed twenty-five entities")

        let category = try #require(schema.entities.first { $0.name == "FinancialCategoryRecord" })
        let categoryAttributes = category.attributes.map(\.name)
        #expect(categoryAttributes.contains("colorTokenRawValue"), "version 13 introduced the colour token")
        #expect(categoryAttributes.contains("symbolName"), "version 13 introduced the symbol")
        #expect(categoryAttributes.contains("summary"), "version 13 introduced the summary")

        let snapshot = try #require(schema.entities.first { $0.name == "CompletedAccountSnapshotRecord" })
        let snapshotAttributes = snapshot.attributes.map(\.name)
        #expect(
            !snapshotAttributes.contains("frozenTotalsCanonicalJSON"),
            "the frozen totals arrived at version 14, so version 13 must not carry them"
        )
        #expect(
            snapshotAttributes.contains("totalSummaryCanonicalJSON"),
            "version 13 carried the total summary blob, which version 14 leaves in place"
        )
    }
}
