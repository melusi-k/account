import Foundation
import SwiftData
import Testing
@testable import Account

/// The entity hashes the frozen version 12 definitions produce, and a check that they stay put.
///
/// Version 12 is the schema v0.2.1325 shipped: the Category Intelligence records joined it, and it is
/// the first version where `FinancialCategoryRecord` was still the shape it had before the #262
/// metadata fields. These values describe a shape that exists in the wild, so they are captured from
/// this test's own first run and then never edited again. If one changes, an edit reached a frozen
/// copy - that is the moment to stop and look, not to update the number.
@MainActor
struct FrozenVersionTwelveSchemaHashTests {
    /// Recorded from the first run of this test and never edited again.
    private static let recordedEntityHashes: [String: String] = [:]

    private func writeFrozenVersionTwelveStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV12.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        // Version 12 names earlier versions' frozen copies for twenty-two of its twenty-five entities,
        // so the types to touch are the three copies version 12 holds itself: the Category
        // Intelligence records it introduced.
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV12.CategoryRuleRecord>())
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV12.CategoryCandidateRecord>())
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV12.CategorySuggestionRecord>())
    }

    @Test func theFrozenVersionTwelveSchemaProducesTheRecordedHashes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v12-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionTwelveStore(at: storeURL)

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
                version 12's frozen hashes are not recorded yet. Paste these into \
                recordedEntityHashes and never edit them again:
                \(asSwift)
                """)
            return
        }

        #expect(
            Set(recorded.keys) == Set(Self.recordedEntityHashes.keys),
            "the frozen version 12 entity names are not the recorded ones: \(recorded.keys.sorted())"
        )
        for (entity, recordedHash) in Self.recordedEntityHashes {
            #expect(
                recorded[entity] == recordedHash,
                "the frozen \(entity) hash changed: an edit reached a version 12 copy"
            )
        }
    }

    /// Version 12 carries the three Category Intelligence records it introduced, and its
    /// `FinancialCategoryRecord` is the shape from before the #262 metadata fields. That second part
    /// is the reason version 13 exists: a V12 store was written without those fields, and a version
    /// that pointed at the live class would change shape the moment the class gained them.
    @Test func theFrozenVersionTwelveEntitiesAreTheOnesVersionTwelveFroze() throws {
        let schema = Schema(versionedSchema: AccountSchemaV12.self)
        #expect(schema.entities.count == 25, "version 12 listed twenty-five entities")

        for name in ["CategoryRuleRecord", "CategoryCandidateRecord", "CategorySuggestionRecord"] {
            #expect(
                schema.entities.first { $0.name == name } != nil,
                "version 12 introduced \(name), so its frozen set must carry it"
            )
        }

        let category = try #require(schema.entities.first { $0.name == "FinancialCategoryRecord" })
        let attributeNames = category.attributes.map(\.name)
        #expect(
            !attributeNames.contains("colorTokenRawValue"),
            "the colour token arrived at version 13, so version 12 must not carry it"
        )
        #expect(
            !attributeNames.contains("symbolName"),
            "the symbol arrived at version 13, so version 12 must not carry it"
        )
        #expect(
            !attributeNames.contains("summary"),
            "the summary arrived at version 13, so version 12 must not carry it"
        )
    }
}
