import Foundation
import SwiftData
import Testing
@testable import Account

/// The sixteen entity hashes the published v0.2.708 build recorded for its version 6 schema, and a
/// check that the frozen version 6 definitions produce the same sixteen.
///
/// The values below were read from a store that build wrote: its `Z_METADATA` records
/// `NSStoreModelVersionIdentifiers` as `["6.0.0"]` and sixteen `NSStoreModelVersionHashes`, one per
/// entity. They come from the `v6 store hashes` workflow, which checks out the tag, opens a store with
/// the tag's own definitions, and prints what the store recorded. Nothing in this branch produced
/// them, so they cannot agree with a wrong schema by construction.
///
/// This is the question the version 6 freeze rests on. SwiftData computes a schema hash from each
/// entity's name and attributes, so if the frozen definitions present the same entity names with the
/// same attributes, they produce the same hashes and a store written by v0.2.708 matches the plan.
/// One differing value here means his phone would fail to open its store again, which is far cheaper
/// to find in a test.
@MainActor
struct FrozenVersionSixSchemaHashTests {
    private static let shippedEntityHashes: [String: String] = [
        "AmendmentEventRecord": "3M+a0blC6rY5/6EaMqT+5596SAggcFN82Q8tgnNf3cA=",
        "BudgetAllocationRecord": "HCVdpFzl64GKwrEisJKJV+I/SL+M5mTk+9l7pZB6UbE=",
        "BudgetRecord": "04IMxwKwgmilB5HZBURWlithEqsua/4gt3agUPW7UG0=",
        "CategoryRecord": "tN91yziGrtqqU8CoiUEwvG1TzHJ7Vz5jiABZm4EQ+pk=",
        "CommitmentPauseIntervalRecord": "Aama+TKdFcke819zZSbUH6aq0jlr6xNWFNi4i8C1YTw=",
        "CommitmentRecord": "EGI519Pr+pewC50zkDCEYGv09IMOJqnzCQ2imXSloD0=",
        "CompletedAccountEntrySnapshotRecord": "nZfBQFoCH8RRISoaJeuDxz3PTKgArrhNXt7bGRlj90g=",
        "CompletedAccountSnapshotRecord": "Yda8ezOdCfU+FnXp2NMzAduSIIYXU3JA2E3lKLzfYHk=",
        "ExpectedIncomeEventRecord": "GTDbSKDME1VcMqfJRYBGxuZCmLbbWtfPx0ysc2Ecu8w=",
        "FinancialAccountRecord": "pvjJWF6I4D771Ggmerg6g4aB306wzezc5cE4Pg2UHRY=",
        "FinancialCategoryRecord": "o0+cuq4XeD73js5dC/bLwcSRoQGcc7xbw/30+Xiy6AA=",
        "IncomeSourceRecord": "624Dg5gcyzwPNYAyXd1KxkB/etdHE7UUeirSNwgQtww=",
        "TransactionAmendmentRecord": "EqP/S/oTG5Q8XaJzTY4SbpDmkrNp/6pNXu+ElPxZyx0=",
        "TransactionRecord": "XkUJTENp0rUat0XbZqe44lHwVMNtX2ag+KKQj8DsUpA=",
        "WorkingAccountEntryRecord": "5zd3jsGs16+501fwAVveHMsWeHNLu6NFvGbJk9PwdNQ=",
        "WorkingAccountRecord": "NvMSf9PVBrh4AApKEcjuqoGa2JLFtg/g7Voz/H7NNg8="
    ]

    /// Writes a store with the frozen version 6 definitions and nothing else, then lets go of the
    /// container so the file can be read from the outside.
    private func writeFrozenVersionSixStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV6.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV6.TransactionRecord>())
    }

    @Test func theFrozenVersionSixSchemaProducesTheHashesTheShippedBuildRecorded() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v6-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionSixStore(at: storeURL)

        let metadata = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let hashes = try #require(
            metadata["NSStoreModelVersionHashes"] as? [String: Data],
            "the store records no entity hashes"
        )
        let recorded = hashes.mapValues { $0.base64EncodedString() }

        #expect(
            Set(recorded.keys) == Set(Self.shippedEntityHashes.keys),
            "the frozen version 6 entity names are not the ones the shipped store records: \(recorded.keys.sorted())"
        )
        for (entity, shippedHash) in Self.shippedEntityHashes {
            #expect(
                recorded[entity] == shippedHash,
                "the frozen \(entity) hash is not the one the shipped v0.2.708 store records"
            )
        }
    }

    /// The frozen version 6 entities keep the shipped property sets, so a later field added to a live
    /// class cannot silently reach them.
    @Test func theFrozenVersionSixEntitiesAreTheShippedShape() throws {
        let schema = Schema(versionedSchema: AccountSchemaV6.self)
        let transaction = try #require(schema.entities.first { $0.name == "TransactionRecord" })
        let names = Set(transaction.attributes.map(\.name))
        #expect(names.contains("descriptionText"))
        #expect(names.contains("transferDirectionRawValue"))
        #expect(names.count == 19, "version 6 stored nineteen transaction properties and nothing else")
        #expect(schema.entities.count == 16, "version 6 listed sixteen entities")
    }
}
