import Foundation
import SwiftData
import Testing
@testable import Account

/// The store the published v0.2.594 build wrote, opened by the current plan.
///
/// Every other migration test in this suite writes its own fixture with this repository's types,
/// which cannot catch the failure this one is for: a version whose listed models are the live
/// classes silently changes its schema hash whenever one of those classes gains a field, and a store
/// written by the build that shipped that version then matches nothing in the plan.
///
/// The fixture here was written by v0.2.594 itself. `Tests/Fixtures/v3-store/default.store` comes
/// from the `v3 store fixture` workflow, which checks out the tag, runs a writer test against the
/// tag's own definitions, and commits the resulting store and its sidecars. It is not produced by
/// anything in this branch, so it cannot agree with a wrong schema by construction.
///
/// If the fixture is missing the test fails rather than skipping: a proof that quietly stops running
/// is worse than no proof.
@MainActor
struct ShippedStoreOpensTests {
    private static let expectedTransactionIDs: [String: String] = [
        "00000000-0000-4000-8000-0000000000A1": "412.50",
        "00000000-0000-4000-8000-0000000000A2": "88.00",
        "00000000-0000-4000-8000-0000000000A3": "1200.00"
    ]

    private func fixtureDirectory() -> URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Fixtures/v3-store", directoryHint: .isDirectory)
    }

    /// Copies the fixture out of the repository so the committed store is never modified by a run.
    private func copyOfFixtureStore() throws -> URL {
        let source = fixtureDirectory().appending(path: "default.store")
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: source.path()) else {
            throw ShippedStoreFixtureError.missing(source.path())
        }
        let directory = fileManager.temporaryDirectory
            .appending(path: "shipped-v3-store-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["default.store", "default.store-wal", "default.store-shm"] {
            let from = fixtureDirectory().appending(path: name)
            guard fileManager.fileExists(atPath: from.path()) else { continue }
            try fileManager.copyItem(at: from, to: directory.appending(path: name))
        }
        return directory.appending(path: "default.store")
    }

    @Test func aStoreWrittenByThePublishedBuildOpensThroughTheCurrentPlan() throws {
        let storeURL = try copyOfFixtureStore()

        // What the store says about itself before this build touches it: a version 3 record set.
        let before = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let beforeHashes = try #require(before["NSStoreModelVersionHashes"] as? [String: Data])
        #expect(beforeHashes["TransactionRecord"] != nil)
        let beforeDigest = try #require(StoreDiagnostics.recordedSchemaDigest(at: storeURL))

        // Open it the way the app does, through the plan.
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = container.mainContext

        // Every row the published build wrote is still there, with its values.
        let transactions = try context.fetch(FetchDescriptor<TransactionRecord>())
        #expect(transactions.count == Self.expectedTransactionIDs.count)
        for transaction in transactions {
            let expected = try #require(
                Self.expectedTransactionIDs[transaction.id.uuidString.uppercased()],
                "unexpected transaction \(transaction.id) in the migrated store"
            )
            #expect(transaction.amountCanonical == expected)
            #expect(transaction.currencyCode == "ZAR")
            #expect(transaction.descriptionText == "", "the description arrived with version 5 and defaults empty")
            #expect(transaction.transferDirectionRawValue == nil, "the transfer direction arrived with version 6 and defaults nil")
        }

        // And the store now reports the current version, which is what a successful migration means.
        let afterDigest = try #require(StoreDiagnostics.recordedSchemaDigest(at: storeURL))
        #expect(afterDigest != beforeDigest)
        let after = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let afterHashes = try #require(after["NSStoreModelVersionHashes"] as? [String: Data])
        #expect(afterHashes["FinancialAccountRecord"] != nil)
        #expect(afterHashes["TransactionAmendmentRecord"] != nil)
    }

    /// The frozen version 3 entity carries the shipped shape and not the fields later versions added.
    /// This is what keeps the version 3 hash stable; the store above is what proves the hash matches.
    @Test func theFrozenVersionThreeEntityIsTheShippedShape() throws {
        let schema = Schema(versionedSchema: AccountSchemaV3.self)
        let entity = try #require(schema.entities.first { $0.name == "TransactionRecord" })
        let names = Set(entity.attributes.map(\.name))
        #expect(!names.contains("descriptionText"))
        #expect(!names.contains("transferDirectionRawValue"))
        for shipped in [
            "id", "kindRawValue", "amountCanonical", "currencyCode", "dateISO",
            "periodStartISO", "periodEndISO", "accountID", "categoryID",
            "linkedExpectedEventID", "linkedCommitmentID", "linkedSavingsGoalID",
            "linkedTransactionID", "conversionEvidenceJSON", "note", "createdAt", "updatedAt"
        ] {
            #expect(names.contains(shipped), "the shipped version 3 record had \(shipped)")
        }
        #expect(names.count == 17, "version 3 stored seventeen properties and nothing else")
    }
}

enum ShippedStoreFixtureError: Error, CustomStringConvertible {
    case missing(String)

    var description: String {
        switch self {
        case .missing(let path):
            return """
            The published-build store fixture is missing at \(path). Run the "v3 store fixture" \
            workflow, which writes it with the v0.2.594 definitions and commits it.
            """
        }
    }
}
