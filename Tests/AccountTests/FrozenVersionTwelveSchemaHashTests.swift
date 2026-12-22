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
        "WorkingAccountRecord": "NvMSf9PVBrh4AApKEcjuqoGa2JLFtg/g7Voz/H7NNg8="
    ]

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
