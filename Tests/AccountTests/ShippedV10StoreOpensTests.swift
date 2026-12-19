import Foundation
import SwiftData
import Testing
@testable import Account

/// The store the published v0.2.1123 build wrote, opened by the current plan.
///
/// This is the regression that broke v0.2.1139 on a real phone: V10 listed the live model classes
/// instead of frozen copies, so when V11 added three defaulted fields to `TransactionRecord`, V10's
/// model set changed with the live class and the plan could no longer recognise a store that a shipped
/// build had written. The app failed at container load with "Cannot use staged migration with an
/// unknown model version", before any stage ran.
///
/// The fixture here was written by v0.2.1123 itself. `Tests/Fixtures/v10-store/default.store` comes
/// from the `v10 store fixture` workflow, which checks out the tag, runs a writer test against the
/// tag's own definitions, and commits the resulting store and its sidecars. It is not produced by
/// anything on this branch, so it cannot agree with a wrong schema by construction.
///
/// If the fixture is missing the test fails rather than skipping: a proof that quietly stops running
/// is worse than no proof.
@MainActor
struct ShippedV10StoreOpensTests {
    private static let expectedTransactionIDs: [String: String] = [
        "00000000-0000-4000-8000-0000000000B1": "412.50",
        "00000000-0000-4000-8000-0000000000B2": "88.00",
        "00000000-0000-4000-8000-0000000000B3": "1200.00"
    ]

    private static let expectedRuleCategoryID = "00000000-0000-4000-8000-0000000000B9"

    private func fixtureDirectory() -> URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "Fixtures/v10-store", directoryHint: .isDirectory)
    }

    /// Copies the fixture out of the repository so the committed store is never modified by a run.
    private func copyOfFixtureStore() throws -> URL {
        let source = fixtureDirectory().appending(path: "default.store")
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: source.path()) else {
            throw ShippedV10StoreFixtureError.missing(source.path())
        }
        let directory = fileManager.temporaryDirectory
            .appending(path: "shipped-v10-store-\(UUID().uuidString)", directoryHint: .isDirectory)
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

        // What the store says about itself before this build touches it: the version 10 record set,
        // including the rule record V10 introduced.
        let before = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let beforeHashes = try #require(before["NSStoreModelVersionHashes"] as? [String: Data])
        #expect(beforeHashes["TransactionRecord"] != nil)
        #expect(beforeHashes["RolloverRuleRecord"] != nil)
        let beforeDigest = try #require(StoreDiagnostics.recordedSchemaDigest(at: storeURL))

        // Open it the way the app does, through the plan. This is the line that failed on the phone.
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
            #expect(transaction.importBatchID == nil, "the import batch arrived with version 11 and defaults nil")
            #expect(transaction.sourceRecordNumber == nil, "the source record number arrived with version 11 and defaults nil")
            #expect(transaction.sourceValuesJSON == nil, "the source values arrived with version 11 and defaults nil")
        }

        // The record type V10 itself introduced has to survive the climb too, with its rule intact.
        let rules = try context.fetch(FetchDescriptor<RolloverRuleRecord>())
        #expect(rules.count == 1)
        #expect(rules.first?.categoryID.uuidString.uppercased() == Self.expectedRuleCategoryID)
        #expect(rules.first?.ruleRawValue == RolloverRule.carry.rawValue)

        // And the store now reports a different record set, which is what a completed climb means.
        let afterDigest = try #require(StoreDiagnostics.recordedSchemaDigest(at: storeURL))
        #expect(afterDigest != beforeDigest)
        let after = try #require(StoreDiagnostics.recordedMetadata(at: storeURL))
        let afterHashes = try #require(after["NSStoreModelVersionHashes"] as? [String: Data])
        #expect(afterHashes["ImportBatchRecord"] != nil, "the climb must reach the version that adds the batch record")
    }

    /// The hashes the shipped store recorded are the hashes today's version 10 produces.
    ///
    /// This is the field-by-field lock rather than a captured constant: if a frozen copy drifts, the two
    /// lists stop matching, and the store a shipped build wrote would stop being recognisable again.
    @Test func theShippedStoreRecordedTheSameVersionTenHashesWeProduceToday() throws {
        let storeURL = try copyOfFixtureStore()
        let shipped = StoreDiagnostics.recordedEntityHashes(at: storeURL)
        #expect(!shipped.isEmpty, "the shipped store must record its entity hashes")

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "v10-fresh-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let freshURL = directory.appending(path: "default.store")
        _ = try ModelContainer(
            for: Schema(versionedSchema: AccountSchemaV10.self),
            configurations: ModelConfiguration(url: freshURL)
        )
        let ours = StoreDiagnostics.recordedEntityHashes(at: freshURL)
        #expect(ours == shipped, "today's version 10 must record exactly the hashes the shipped build recorded")
    }

    /// The frozen version 10 entity carries the shipped shape and not the fields version 11 added.
    /// This is what keeps the version 10 hash stable; the store above is what proves it matches.
    @Test func theFrozenVersionTenEntityIsTheShippedShape() throws {
        let schema = Schema(versionedSchema: AccountSchemaV10.self)
        let entity = try #require(schema.entities.first { $0.name == "TransactionRecord" })
        let names = Set(entity.attributes.map(\.name))
        #expect(!names.contains("importBatchID"))
        #expect(!names.contains("sourceRecordNumber"))
        #expect(!names.contains("sourceValuesJSON"))
        for shipped in [
            "id", "kindRawValue", "amountCanonical", "currencyCode", "dateISO",
            "periodStartISO", "periodEndISO", "accountID", "categoryID",
            "linkedExpectedEventID", "linkedCommitmentID", "linkedSavingsGoalID",
            "linkedTransactionID", "conversionEvidenceJSON", "descriptionText",
            "transferDirectionRawValue", "note", "createdAt", "updatedAt"
        ] {
            #expect(names.contains(shipped), "the shipped version 10 record had \(shipped)")
        }
        #expect(names.count == 19, "version 10 stored nineteen properties and nothing else")

        // V10 introduced the rule record, so its frozen copy must be the shipped four properties.
        let rule = try #require(schema.entities.first { $0.name == "RolloverRuleRecord" })
        #expect(Set(rule.attributes.map(\.name)) == ["id", "categoryID", "ruleRawValue", "updatedAt"])
    }
}

enum ShippedV10StoreFixtureError: Error, CustomStringConvertible {
    case missing(String)

    var description: String {
        switch self {
        case .missing(let path):
            return """
            The published-build store fixture is missing at \(path). Run the "v10 store fixture" \
            workflow, which writes it with the v0.2.1123 definitions and commits it.
            """
        }
    }
}
