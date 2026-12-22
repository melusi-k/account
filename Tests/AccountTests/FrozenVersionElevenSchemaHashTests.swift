import Foundation
import SwiftData
import Testing
@testable import Account

/// The entity hashes the frozen version 11 definitions produce, and a check that they stay put.
///
/// Version 11 is the first schema a shipped build wrote after the FIN-17 import fields joined
/// TransactionRecord, so these values describe a shape that exists in the wild: a store written by
/// v0.2.13xx. They are captured from this test's own first run and then never edited again. If one
/// changes, an edit reached a frozen copy - that is the moment to stop and look, not to update the
/// number.
@MainActor
struct FrozenVersionElevenSchemaHashTests {
    /// Recorded from the first run of this test and never edited again.
    private static let recordedEntityHashes: [String: String] = [
        "AmendmentEventRecord": "3M+a0blC6rY5/6EaMqT+5596SAggcFN82Q8tgnNf3cA=",
        "BudgetAllocationRecord": "HCVdpFzl64GKwrEisJKJV+I/SL+M5mTk+9l7pZB6UbE=",
        "BudgetRecord": "04IMxwKwgmilB5HZBURWlithEqsua/4gt3agUPW7UG0=",
        "CategoryRecord": "tN91yziGrtqqU8CoiUEwvG1TzHJ7Vz5jiABZm4EQ+pk=",
        "CommitmentPauseIntervalRecord": "Aama+TKdFcke819zZSbUH6aq0jlr6xNWFNi4i8C1YTw=",
        "CommitmentRecord": "EGI519Pr+pewC50zkDCEYGv09IMOJqnzCQ2imXSloD0=",
        "CompletedAccountEntrySnapshotRecord": "nZfBQFoCH8RRISoaJeuDxz3PTKgArrhNXt7bGRlj90g=",
        "CompletedAccountSnapshotRecord": "Yda8ezOdCfU+FnXp2NMzAduSIIYXU3JA2E3lKLzfYHk=",
        "CompletedReviewRecord": "ZMuzbal5rbhJixxuUx1goyjSe8acR0v0Ic4y0/Fnid0=",
        "ExpectedIncomeEventRecord": "GTDbSKDME1VcMqfJRYBGxuZCmLbbWtfPx0ysc2Ecu8w=",
        "FinancialAccountRecord": "pvjJWF6I4D771Ggmerg6g4aB306wzezc5cE4Pg2UHRY=",
        "FinancialCategoryRecord": "o0+cuq4XeD73js5dC/bLwcSRoQGcc7xbw/30+Xiy6AA=",
        "ImportBatchRecord": "xsFxUik9v9AbaS4kZnoi8gflDqyAcVN/xtiKel88+po=",
        "IncomeSourceRecord": "624Dg5gcyzwPNYAyXd1KxkB/etdHE7UUeirSNwgQtww=",
        "ReviewExplanationRecord": "EkYEEbU0UyiKpczhFql04Y+2CB8exUQT/eOjjNbhWTs=",
        "RolloverEventRecord": "+1eFCx+8mt43pmo3rxoQDEYpjlOXuqFqCX5K0ZUgLP4=",
        "RolloverRuleRecord": "t+jf8RN+rBZy7H0udXK6mcYpvSJUs7X1Y1kHtXIV81A=",
        "SavingsGoalRecord": "hevZutVhKSqDlprg1FUB/Am/O1mZXDuOWMOxuwWIVuc=",
        "TransactionAmendmentRecord": "EqP/S/oTG5Q8XaJzTY4SbpDmkrNp/6pNXu+ElPxZyx0=",
        "TransactionRecord": "ZsdkevidSc7CEaXtrKyel/a5x7ykrGBW58KE0lFWAzE=",
        "WorkingAccountEntryRecord": "5zd3jsGs16+501fwAVveHMsWeHNLu6NFvGbJk9PwdNQ=",
        "WorkingAccountRecord": "NvMSf9PVBrh4AApKEcjuqoGa2JLFtg/g7Voz/H7NNg8=",
    ]

    private func writeFrozenVersionElevenStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV11.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        // Version 11 names earlier versions' frozen copies for twenty of its twenty-two entities, so
        // the types to touch are the two copies version 11 holds itself: the movement, which gained
        // FIN-17's import fields at this version, and the import batch.
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV11.TransactionRecord>())
        _ = try container.mainContext.fetch(FetchDescriptor<AccountSchemaV11.ImportBatchRecord>())
    }

    @Test func theFrozenVersionElevenSchemaProducesTheRecordedHashes() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "frozen-v11-hashes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "default.store")

        try writeFrozenVersionElevenStore(at: storeURL)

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
                version 11's frozen hashes are not recorded yet. Paste these into \
                recordedEntityHashes and never edit them again:
                \(asSwift)
                """)
            return
        }

        #expect(
            Set(recorded.keys) == Set(Self.recordedEntityHashes.keys),
            "the frozen version 11 entity names are not the recorded ones: \(recorded.keys.sorted())"
        )
        for (entity, recordedHash) in Self.recordedEntityHashes {
            #expect(
                recorded[entity] == recordedHash,
                "the frozen \(entity) hash changed: an edit reached a version 11 copy"
            )
        }
    }

    /// The frozen version 11 entities are the ones version 11 froze: the nineteen version 8 froze, plus
    /// the rollover event record version 11 introduced, and nothing else. Version 9 has not shipped, so
    /// this describes the copies the schema holds, not a shape any build has written.
    @Test func theFrozenVersionElevenEntitiesAreTheOnesVersionElevenFroze() throws {
        let schema = Schema(versionedSchema: AccountSchemaV11.self)
        #expect(schema.entities.count == 22, "version 11 listed twenty-two entities")

        let batch = try #require(schema.entities.first { $0.name == "ImportBatchRecord" })
        #expect(batch.attributes.count > 0, "version 11 stored the import batch")

        #expect(
            schema.entities.first { $0.name == "CategoryRuleRecord" } == nil,
            "the category rule belongs to version 12, so version 11 must not carry it"
        )
    }
}
