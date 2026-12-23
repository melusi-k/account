import Foundation
import SwiftData
import Testing
@testable import Account

/// FIN-05's archive side: the period's plan travels in the same backup as everything else (FIN-02
/// section 9.5), its references survive, and a backup written before budgets existed still restores
/// without disturbing a plan that is already on the device.
@MainActor
struct BudgetArchiveTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    // MARK: Fixtures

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
        let suite = "fin05-archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    private func exported(_ context: ModelContext, defaults: UserDefaults) throws -> ArchivePayload {
        try ArchiveExporter.export(from: context, defaults: defaults, appVersion: "test", now: t0)
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func period(containing iso8601: String) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: 1)
    }

    /// A period's plan: one budget with two planned categories, against one expected income event.
    private func seedPlan(_ context: ModelContext) throws -> (BudgetRecord, [BudgetAllocationRecord]) {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        _ = try IncomeManagement.createEvent(
            sourceID: nil,
            expectedDate: try date("2026-01-05"),
            amount: try amount("32000.00"),
            note: nil,
            accountingDay: 1,
            in: context
        )
        let january = try period(containing: "2026-01-15")
        let budget = try BudgetManagement.openBudget(period: january, in: context)
        var allocations: [BudgetAllocationRecord] = []
        for (label, value) in [("Groceries", "4000.00"), ("Transport", "1500.00")] {
            let category = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
            allocations.append(try BudgetManagement.setAllocation(
                budgetID: budget.id,
                categoryID: category.id,
                amount: try amount(value),
                in: context
            ))
        }
        return (budget, allocations)
    }

    // MARK: Export and codec

    @Test func exportCarriesThePlanAndItsReferences() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (budget, allocations) = try seedPlan(context)

        let payload = try exported(context, defaults: defaults)
        let budgets = try #require(payload.budgets)
        let lines = try #require(payload.budgetAllocations)

        #expect(budgets.map(\.id) == [budget.id])
        #expect(budgets.first?.periodStartISO == "2026-01-01")
        #expect(budgets.first?.statusRawValue == BudgetStatus.open.rawValue)
        #expect(Set(lines.map(\.id)) == Set(allocations.map(\.id)))
        #expect(lines.allSatisfy { $0.budgetID == budget.id })
        #expect(payload.counts.budgets == 1)
        #expect(payload.counts.budgetAllocations == 2)

        let decoded = try ArchiveCodec.decode(try ArchiveCodec.encode(payload))
        #expect(decoded.budgets?.map(\.id) == budgets.map(\.id))
        #expect(Set(decoded.budgetAllocations?.map(\.id) ?? []) == Set(lines.map(\.id)))
        #expect(ArchiveCodec.currentFormatVersion == 10)
    }

    @Test func aPlanThatDoesNotHoldTogetherIsRejected() throws {
        let context = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedPlan(context)

        var payload = try exported(context, defaults: defaults)
        payload.budgetAllocations?[0].budgetID = UUID()
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("points at a missing budget") })

        payload = try exported(context, defaults: defaults)
        payload.budgetAllocations?[0].categoryID = UUID()
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("points at a missing category") })

        payload = try exported(context, defaults: defaults)
        let second = try #require(payload.budgets?.first)
        payload.budgets?.append(second)
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("two budgets share one accounting period") })

        payload = try exported(context, defaults: defaults)
        payload.budgets?[0].statusRawValue = "paused"
        #expect(ArchiveCodec.validate(payload).contains { $0.contains("unknown status") })
    }

    // MARK: Replace

    @Test func replaceMakesThePlanMatchTheArchive() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (keptBudget, keptAllocations) = try seedPlan(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: target)
        let february = try AccountingCalendarEngine.period(containing: try date("2026-02-15"), accountingDay: 1)
        let localBudget = try BudgetManagement.openBudget(period: february, in: target)
        let localCategory = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Housing", in: target))
        _ = try BudgetManagement.setAllocation(
            budgetID: localBudget.id,
            categoryID: localCategory.id,
            amount: try amount("9500.00"),
            in: target
        )
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let budgets = try target.fetch(FetchDescriptor<BudgetRecord>())
        #expect(budgets.map(\.id) == [keptBudget.id])
        #expect(budgets.first?.periodStartISO == "2026-01-01")
        let lines = try target.fetch(FetchDescriptor<BudgetAllocationRecord>())
        #expect(Set(lines.map(\.id)) == Set(keptAllocations.map(\.id)))
        #expect(lines.allSatisfy { $0.budgetID == keptBudget.id })
    }

    @Test func aBackupFromBeforeBudgetsExistedLeavesThePlanInPlace() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        _ = try seedPlan(source)
        var payload = try exported(source, defaults: defaults)
        // What a format 3 file looks like: it carries no opinion about budgets.
        payload.budgets = nil
        payload.budgetAllocations = nil

        let target = try makeContext()
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: target)
        let january = try period(containing: "2026-01-15")
        let localBudget = try BudgetManagement.openBudget(period: january, in: target)
        let category = try #require(try FinancialCategoryManagement.category(matchingImportedLabel: "Groceries", in: target))
        let localAllocation = try BudgetManagement.setAllocation(
            budgetID: localBudget.id,
            categoryID: category.id,
            amount: try amount("4000.00"),
            in: target
        )
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.replace(payload, into: target, defaults: targetDefaults)

        let budgets = try target.fetch(FetchDescriptor<BudgetRecord>())
        #expect(budgets.map(\.id) == [localBudget.id])
        let lines = try target.fetch(FetchDescriptor<BudgetAllocationRecord>())
        #expect(lines.map(\.id) == [localAllocation.id])
    }

    // MARK: Merge

    @Test func mergeAddsThePlanOnceAndIsIdempotent() throws {
        let source = try makeContext()
        let (defaults, clean) = try makeDefaults()
        defer { clean() }
        let (budget, allocations) = try seedPlan(source)
        let payload = try exported(source, defaults: defaults)

        let target = try makeContext()
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: target)
        let (targetDefaults, cleanTarget) = try makeDefaults()
        defer { cleanTarget() }

        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        #expect(try target.fetch(FetchDescriptor<BudgetRecord>()).map(\.id) == [budget.id])
        #expect(Set(try target.fetch(FetchDescriptor<BudgetAllocationRecord>()).map(\.id)) == Set(allocations.map(\.id)))

        // Merging the same backup again changes nothing and never doubles the plan.
        _ = try ArchiveImporter.merge(payload, into: target, defaults: targetDefaults)
        #expect(try target.fetch(FetchDescriptor<BudgetRecord>()).count == 1)
        #expect(try target.fetch(FetchDescriptor<BudgetAllocationRecord>()).count == 2)
    }
}
