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
    private static let recordedEntityHashes: [String: String] = [
        "AmendmentEventRecord": "3M+a0blC6rY5/6EaMqT+5596SAggcFN82Q8tgnNf3cA=",
        "BudgetAllocationRecord": "HCVdpFzl64GKwrEisJKJV+I/SL+M5mTk+9l7pZB6UbE=",
        "BudgetRecord": "04IMxwKwgmilB5HZBURWlithEqsua/4gt3agUPW7UG0=",
        "CategoryCandidateRecord": "4gLXfME+y/IjXRoS0FIW1fivzYe9zSMTDHVvlkln5TM=",
        "CategoryRecord": "tN91yziGrtqqU8CoiUEwvG1TzHJ7Vz5jiABZm4EQ+pk=",
        "CategoryRuleRecord": "oejlfwe/fIr+6k+bLqCquXIwunSheGVo3kI9p4UoGKM=",
        "CategorySuggestionRecord": "UGG2HWCGy46zCei5iJKo9jJ+tyMyp7DhaDJT4/4S1Gw=",
        "CommitmentPauseIntervalRecord": "Aama+TKdFcke819zZSbUH6aq0jlr6xNWFNi4i8C1YTw=",
        "CommitmentRecord": "EGI519Pr+pewC50zkDCEYGv09IMOJqnzCQ2imXSloD0=",
        "CompletedAccountEntrySnapshotRecord": "nZfBQFoCH8RRISoaJeuDxz3PTKgArrhNXt7bGRlj90g=",
        "CompletedAccountSnapshotRecord": "Yda8ezOdCfU+FnXp2NMzAduSIIYXU3JA2E3lKLzfYHk=",
        "CompletedReviewRecord": "ZMuzbal5rbhJixxuUx1goyjSe8acR0v0Ic4y0/Fnid0=",
        "ExpectedIncomeEventRecord": "GTDbSKDME1VcMqfJRYBGxuZCmLbbWtfPx0ysc2Ecu8w=",
        "FinancialAccountRecord": "pvjJWF6I4D771Ggmerg6g4aB306wzezc5cE4Pg2UHRY=",
        "FinancialCategoryRecord": "n+AOYkcTBk/YHVlY85Ois5cn7JhFd7umq26azoRVqhg=",
        "ImportBatchRecord": "xsFxUik9v9AbaS4kZnoi8gflDqyAcVN/xtiKel88+po=",
        "IncomeSourceRecord": "624Dg5gcyzwPNYAyXd1KxkB/etdHE7UUeirSNwgQtww=",
        "ReviewExplanationRecord": "EkYEEbU0UyiKpczhFql04Y+2CB8exUQT/eOjjNbhWTs=",
        "RolloverEventRecord": "+1eFCx+8mt43pmo3rxoQDEYpjlOXuqFqCX5K0ZUgLP4=",
        "RolloverRuleRecord": "t+jf8RN+rBZy7H0udXK6mcYpvSJUs7X1Y1kHtXIV81A=",
        "SavingsGoalRecord": "hevZutVhKSqDlprg1FUB/Am/O1mZXDuOWMOxuwWIVuc=",
        "TransactionAmendmentRecord": "EqP/S/oTG5Q8XaJzTY4SbpDmkrNp/6pNXu+ElPxZyx0=",
        "TransactionRecord": "TgurOF0C3Nt9WUfBAQrIJbIkce5DRRPhm++1K2KgpGs=",
        "WorkingAccountEntryRecord": "5zd3jsGs16+501fwAVveHMsWeHNLu6NFvGbJk9PwdNQ=",
        "WorkingAccountRecord": "NvMSf9PVBrh4AApKEcjuqoGa2JLFtg/g7Voz/H7NNg8=",
    ]

    private func writeFrozenVersionThirteenStore(at storeURL: URL) throws {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV13.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        // Version 13 holds frozen copies of all twenty-five entities it lists, so any of them can be
        // touched here; the category is the one whose shape this version added.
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
