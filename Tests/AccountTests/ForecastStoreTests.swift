import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
struct ForecastStoreTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container.mainContext
    }

    private func addOnceOff(
        in context: ModelContext,
        name: String,
        due: String,
        categoryID: UUID,
        amount: String? = nil,
        currency: String? = nil,
        ended: String? = nil
    ) throws {
        context.insert(CommitmentRecord(
            name: name,
            categoryID: categoryID,
            kindRawValue: CommitmentKind.onceOff.rawValue,
            dueDateISO: due,
            amountCanonical: amount,
            currencyCode: currency,
            effectiveEndDateISO: ended
        ))
        try context.save()
    }

    @Test func noCommitmentsGivesThreeEmptyPeriods() throws {
        let context = try makeContext()
        let today = try CivilDate(iso8601: "2027-01-10")
        let result = try ForecastStore.forecast(today: today, accountingDay: 1, in: context)
        #expect(result.count == 3)
        #expect(result.allSatisfy { $0.items.isEmpty })
    }

    @Test func aStoredCommitmentIsForecastWithItsCategoryAndRecordedAmount() throws {
        let context = try makeContext()
        let category = CategoryRecord(kindRawValue: "custom", name: "Family")
        context.insert(category)
        try addOnceOff(
            in: context,
            name: "Car service",
            due: "2027-01-20",
            categoryID: category.id,
            amount: "1500.5",
            currency: "ZAR"
        )
        let today = try CivilDate(iso8601: "2027-01-10")
        let result = try ForecastStore.forecast(today: today, accountingDay: 1, in: context)
        let item = try #require(result[0].items.first)
        #expect(item.commitmentName == "Car service")
        #expect(item.categoryLabel == "Family")
        #expect(item.amount?.canonicalValue == "1500.5")
        #expect(item.amount?.currencyCode == "ZAR")
        #expect(result[0].totals.map(\.currencyCode) == ["ZAR"])
    }

    @Test func aCommitmentWithoutAnAmountIsADateOnly() throws {
        let context = try makeContext()
        try addOnceOff(in: context, name: "School run", due: "2027-01-20", categoryID: UUID())
        let today = try CivilDate(iso8601: "2027-01-10")
        let result = try ForecastStore.forecast(today: today, accountingDay: 1, in: context)
        #expect(result[0].items.count == 1)
        #expect(result[0].items[0].amount == nil)
        #expect(result[0].totals.isEmpty)
    }

    @Test func aCommitmentEndedBeforeItsDueDateIsLeftOut() throws {
        let context = try makeContext()
        try addOnceOff(
            in: context,
            name: "Cancelled",
            due: "2027-01-20",
            categoryID: UUID(),
            ended: "2027-01-15"
        )
        let today = try CivilDate(iso8601: "2027-01-10")
        let result = try ForecastStore.forecast(today: today, accountingDay: 1, in: context)
        #expect(result.allSatisfy { $0.items.isEmpty })
    }

    @Test func forecastingNeverChangesStoredRecords() throws {
        let context = try makeContext()
        try addOnceOff(in: context, name: "Car service", due: "2027-01-20", categoryID: UUID())
        let today = try CivilDate(iso8601: "2027-01-10")
        _ = try ForecastStore.forecast(today: today, accountingDay: 1, in: context)
        #expect(context.hasChanges == false)
        #expect(try context.fetch(FetchDescriptor<CommitmentRecord>()).count == 1)
    }
}

