import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-04's archive side: the financial categories join the existing backup format with the same
/// merge and replace semantics as every other record (FIN-02 section 9.5, AC-032 to AC-037), and
/// a backup written before they existed still restores.
@MainActor
struct FinancialCategoryArchiveTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func makeDefaults() throws -> (UserDefaults, () -> Void) {
        let suite = "fin04-archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private func exported(_ context: ModelContext, defaults: UserDefaults) throws -> ArchivePayload {
        try ArchiveExporter.export(from: context, defaults: defaults, appVersion: "test", now: t0)
    }

    private func emptyPayload() -> ArchivePayload {
        ArchivePayload(
            createdAt: t0,
            appVersion: "test",
            schemaVersion: "2.0.0",
            settings: ArchiveSettings(),
            categories: [],
            commitments: [],
            pauseIntervals: [],
            workingAccounts: [],
            workingEntries: [],
            completedSnapshots: [],
            completedEntries: [],
            amendmentEvents: []
        )
    }

    // MARK: Export and codec

    @Test func exportCarriesEveryFinancialCategory() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        let groceries = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: context))
        let groceriesID = groceries.id
        try FinancialCategoryManagement.archive(id: groceriesID, in: context)

        let payload = try exported(context, defaults: defaults)
        let categories = try #require(payload.financialCategories)
        #expect(categories.count == FinancialCategoryDefaults.all.count)
        #expect(payload.counts.financialCategories == FinancialCategoryDefaults.all.count)
        let archivedIsCarried = categories.contains { $0.id == groceriesID && $0.isArchived && $0.name == "Groceries" }
        #expect(archivedIsCarried)

        let decoded = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        #expect(decoded.financialCategories?.count == categories.count)
        #expect(decoded.counts.financialCategories == categories.count)
        #expect(Set(decoded.financialCategories?.map(\.id) ?? []) == Set(categories.map(\.id)))
        #expect(ArchiveCodec.currentFormatVersion == 10)
    }

    // MARK: Replace

    @Test func replaceMakesTheStoreMatchTheArchive() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: source)
        try FinancialCategoryManagement.create(kind: .savings, name: "Holiday fund", in: source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        target.insert(FinancialCategoryRecord(name: "Local only", kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 10))
        try target.save()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }
        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let names = try target.fetch(FetchDescriptor<FinancialCategoryRecord>()).map(\.name).sorted()
        #expect(names.contains("Holiday fund"))
        #expect(names.contains("Local only") == false)
        #expect(names.count == FinancialCategoryDefaults.all.count + 1)

        // The canonical key travels, so a restored default is still recognisable as the default.
        let restored = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: target))
        #expect(restored.canonicalKey == "housing")
    }

    // MARK: Merge

    @Test func mergeAddsImportedCategoriesAndFlagsSameNames() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: source)
        try FinancialCategoryManagement.create(kind: .savings, name: "Holiday fund", in: source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        target.insert(FinancialCategoryRecord(name: "Holiday fund", kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 10))
        try target.save()
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        let summary = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        let flagged = summary.similarNames.contains { $0.kind == .financialCategory }
        #expect(flagged)
        // A record is never merged on name alone: both sides keep their own record.
        #expect(try target.fetch(FetchDescriptor<FinancialCategoryRecord>()).count == FinancialCategoryDefaults.all.count + 2)
        #expect(try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: target)?.canonicalKey == "housing")
    }

    // MARK: Validation

    @Test func invalidFinancialCategoryPayloadsAreRejected() throws {
        var payload = emptyPayload()
        let sharedID = UUID()
        payload.financialCategories = [
            ArchiveFinancialCategory(FinancialCategoryRecord(id: sharedID, name: "Home", kindRawValue: "expense", sortOrder: 10)),
            ArchiveFinancialCategory(FinancialCategoryRecord(id: sharedID, name: "Home again", kindRawValue: "expense", sortOrder: 20))
        ]
        #expect(ArchiveCodec.validate(payload) == ["duplicate financial category id"])
        #expect(throws: ArchiveError.integrity(["duplicate financial category id"])) {
            _ = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        }

        payload.financialCategories = [
            ArchiveFinancialCategory(FinancialCategoryRecord(id: UUID(), name: "Home", kindRawValue: "investment", sortOrder: 10))
        ]
        let problems = ArchiveCodec.validate(payload)
        #expect(problems.count == 1)
        #expect(problems[0].contains("unknown kind"))
        #expect(throws: ArchiveError.self) {
            _ = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        }
    }

    // MARK: A backup from before financial categories

    @Test func aFormatOneArchiveWithoutFinancialCategoriesLeavesThemAlone() throws {
        let context = try makeContext()
        context.insert(FinancialCategoryRecord(name: "Local only", kindRawValue: FinancialCategoryKind.expense.rawValue, sortOrder: 10))
        try context.save()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }

        let payload = emptyPayload()
        #expect(payload.financialCategories == nil)
        let decoded = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        #expect(decoded.financialCategories == nil)

        _ = try ArchiveImporter.replace(decoded, into: context, defaults: defaults)

        // A replace with a backup that predates the record type leaves the categories in place
        // instead of clearing them: that backup had no opinion about them.
        #expect(try context.fetch(FetchDescriptor<FinancialCategoryRecord>()).map(\.name) == ["Local only"])
    }
}
