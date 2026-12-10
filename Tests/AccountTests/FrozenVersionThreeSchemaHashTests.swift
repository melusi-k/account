import Foundation
import SwiftData
import Testing
@testable import Account

/// The twelve entity hashes the published v0.2.594 build recorded for its version 3 schema, and a
/// check that the frozen version 3 definitions produce the same twelve.
///
/// The values below were read from the store that build wrote: its `Z_METADATA` records
/// `NSStoreModelVersionIdentifiers` as `["3.0.0"]` and twelve `NSStoreModelVersionHashes`, one per
/// entity. This is the question the whole fix rests on. SwiftData computes a schema hash from each
/// entity's name and attributes, so if the frozen definitions present the same entity names with the
/// same attributes, they produce the same hashes and a store written by that build matches the plan.
/// One differing value here means a store written by that build would not match, and that is far
/// cheaper to find in a test than on his phone.
///
/// Nothing here needs a store from a device. The comparison is between the hashes that build recorded
/// and the hashes this repository's frozen version 3 produces now.
@MainActor
struct FrozenVersionThreeSchemaHashTests {
    private static let shippedEntityHashes: [String: String] = [
        "AmendmentEventRecord": "3M+a0blC6rY5/6EaMqT+5596SAggcFN82Q8tgnNf3cA=",
        "CategoryRecord": "tN91yziGrtqqU8CoiUEwvG1TzHJ7Vz5jiABZm4EQ+pk=",
        "CommitmentPauseIntervalRecord": "Aama+TKdFcke819zZSbUH6aq0jlr6xNWFNi4i8C1YTw=",
        "CommitmentRecord": "EGI519Pr+pewC50zkDCEYGv09IMOJqnzCQ2imXSloD0=",
        "CompletedAccountEntrySnapshotRecord": "nZfBQFoCH8RRISoaJeuDxz3PTKgArrhNXt7bGRlj90g=",
        "CompletedAccountSnapshotRecord": "Yda8ezOdCfU+FnXp2NMzAduSIIYXU3JA2E3lKLzfYHk=",
        "ExpectedIncomeEventRecord": "GTDbSKDME1VcMqfJRYBGxuZCmLbbWtfPx0ysc2Ecu8w=",
        "FinancialCategoryRecord": "o0+cuq4XeD73js5dC/bLwcSRoQGcc7xbw/30+Xiy6AA=",
        "IncomeSourceRecord": "624Dg5gcyzwPNYAyXd1KxkB/etdHE7UUeirSNwgQtww=",
        "TransactionRecord": "TgurOF0C3Nt9WUfBAQrIJbIkce5DRRPhm++1K2KgpGs=",
        "WorkingAccountEntryRecord": "5zd3jsGs16+501fwAVveHMsWeHNLu6NFvGbJk9PwdNQ=",
        "WorkingAccountRecord": "NvMSf9PVBrh4AApKEcjuqoGa2JLFtg/g7Voz/H7NNg8="
    ]

    /// Writes a store with the frozen version 3 definitions and nothing else, then lets go of the
    /// container so the file can be read from the outside. The container is a local of this function
    /// for the same reason the recovery tests hold theirs in a local: a context whose container has
    /// gone is a trap.
    private func writeFrozenVersionThreeStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV3.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV3.TransactionRecord>())
    }

    @Test func theFrozenVersionThreeSchemaProducesTheHashesTheShippedBuildRecorded() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v3-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionThreeStore(at: storeURL)

        let metadata = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let hashes = try #require(
            metadata["NSStoreModelVersionHashes"] as? [String: Data],
            "the store records no entity hashes"
        )
        let recorded = hashes.mapValues { $0.base64EncodedString() }

        #expect(
            Set(recorded.keys) == Set(Self.shippedEntityHashes.keys),
            "the frozen version 3 entity names are not the ones the shipped store records: \(recorded.keys.sorted())"
        )
        for (entity, shippedHash) in Self.shippedEntityHashes {
            #expect(
                recorded[entity] == shippedHash,
                "the frozen \(entity) hash is not the one the shipped v0.2.594 store records"
            )
        }
    }
}
