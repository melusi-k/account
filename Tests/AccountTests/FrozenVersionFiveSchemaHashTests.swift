import Foundation
import SwiftData
import Testing
@testable import Account

/// Version 5's frozen entities, and what pins them.
///
/// No published build shipped version 5: the tags that carry this schema at all are v0.2.594 (version
/// 3) and v0.2.707/v0.2.708 (version 6). So there is no store anywhere that recorded version 5's
/// hashes, and this test does not pretend otherwise. Two things are pinned instead, and between them a
/// change to a live class cannot reach this version:
///
/// - Fourteen of its fifteen entities are version 6's frozen copies, so they record exactly the
///   sixteen values the v0.2.708 store recorded. That is asserted against that table, which came from
///   a shipped build.
/// - Its own `TransactionRecord` copy is version 3's shape plus FIN-07's description and still without
///   FIN-19's transfer direction, so its hash is not in any shipped table. It is pinned by shape:
///   eighteen properties, named. A property added, removed or renamed in that copy fails here; a
///   property that only changes type would not, which is the one hole in a shape pin and the reason
///   the copy is never edited.
@MainActor
struct FrozenVersionFiveSchemaHashTests {
    /// The sixteen hashes the v0.2.708 store recorded. Version 5 shares fourteen of those entities.
    private static let versionSixHashes: [String: String] = [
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

    private static let versionFiveEntityNames: Set<String> = [
        "AmendmentEventRecord", "BudgetAllocationRecord", "BudgetRecord", "CategoryRecord",
        "CommitmentPauseIntervalRecord", "CommitmentRecord", "CompletedAccountEntrySnapshotRecord",
        "CompletedAccountSnapshotRecord", "ExpectedIncomeEventRecord", "FinancialCategoryRecord",
        "IncomeSourceRecord", "TransactionAmendmentRecord", "TransactionRecord",
        "WorkingAccountEntryRecord", "WorkingAccountRecord"
    ]

    private func writeFrozenVersionFiveStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV5.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV5.TransactionRecord>())
    }

    @Test func theFrozenVersionFiveEntitiesAreVersionSixCopiesAndRecordTheirHashes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v5-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionFiveStore(at: storeURL)

        let metadata = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let hashes = try #require(
            metadata["NSStoreModelVersionHashes"] as? [String: Data],
            "the store records no entity hashes"
        )
        let recorded = hashes.mapValues { $0.base64EncodedString() }

        #expect(Set(recorded.keys) == Self.versionFiveEntityNames, "version 5 listed fifteen entities")
        for (entity, recordedHash) in recorded where entity != "TransactionRecord" {
            #expect(
                recordedHash == Self.versionSixHashes[entity],
                "the frozen \(entity) is not version 6's copy, so version 5 is not pinned by a shipped value"
            )
        }
    }

    /// Version 5's own transaction record: FIN-07's description, and still no FIN-19 transfer
    /// direction. This is the shape that shipped inside version 6 as well, minus that one field.
    @Test func theFrozenVersionFiveTransactionRecordIsTheShippedShape() throws {
        let schema = Schema(versionedSchema: AccountSchemaV5.self)
        let transaction = try #require(schema.entities.first { $0.name == "TransactionRecord" })
        let names = Set(transaction.attributes.map(\.name))
        #expect(names.contains("descriptionText"))
        #expect(!names.contains("transferDirectionRawValue"), "the transfer direction arrived with version 6")
        #expect(names.count == 18, "version 5 stored eighteen transaction properties and nothing else")
        #expect(
            ObjectIdentifier(AccountSchemaV5.TransactionRecord.self)
                != ObjectIdentifier(AccountSchemaV6.TransactionRecord.self),
            "version 5 keeps its own copy rather than borrowing version 6's"
        )
    }
}
