import Foundation
import SwiftData
import Testing
@testable import Account

@MainActor
struct CommitmentShortcutIntentTests {
    // MARK: Fixtures

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func amount(_ value: String, _ currencyCode: String = "ZAR") throws -> DecimalAmount {
        try DecimalAmount(value: value, currencyCode: currencyCode)
    }

    private func period(containing iso8601: String, accountingDay: Int = 1) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date(iso8601), accountingDay: accountingDay)
    }

    private func category(_ context: ModelContext, _ label: String) throws -> FinancialCategoryRecord {
        try FinancialCategoryManagement.seedDefaultsIfNeeded(in: context)
        return try #require(try FinancialCategoryManagement.category(matchingImportedLabel: label, in: context))
    }

    private func starterCategory(_ context: ModelContext) throws -> CategoryRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        return try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
    }

    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String = "Rent",
        firstDue: String = "2026-01-01",
        amountText: String = "1000.00",
        currencyCode: String = "ZAR"
    ) throws -> CommitmentRecord {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = try starterCategory(context).id
        draft.kind = .recurring
        draft.recurringFirstDueDate = try date(firstDue)
        draft.recurringActivationDate = try date(firstDue)
        draft.recurringFrequency = .monthly
        draft.amountText = amountText
        draft.currencyCode = currencyCode
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    @Test func addDraftValidatesAndAnEmptyNameDoesNot() throws {
        let day = try date("2026-01-01")
        let good = AddCommitmentIntent.draft(name: "Rent", categoryID: UUID(), repeats: .monthly, due: day, amount: "1000", currencyCode: "ZAR")
        let bad = AddCommitmentIntent.draft(name: " ", categoryID: UUID(), repeats: .onceOff, due: day, amount: nil, currencyCode: "ZAR")
        #expect(CommitmentDraftValidation.validated(good) != nil)
        #expect(CommitmentDraftValidation.validated(bad) == nil)
    }

    @Test func markPaidTakesTheNextUnansweredOccurrence() throws {
        let context = try makeContainer().mainContext
        let record = try commitment(context)
        let day = try date("2026-01-01")
        let result = try MarkCommitmentPaidIntent.markPaid(commitmentID: record.id, today: day, accountingDay: 1, in: context)
        #expect(result?.outcome == .recorded)
        #expect(result?.date == day)
        #expect(try MarkCommitmentPaidIntent.markPaid(commitmentID: record.id, today: day, accountingDay: 1, in: context) == nil)
    }

    @Test func markPaidTakesAnOverdueOccurrenceAndNeverPaysAhead() throws {
        let context = try makeContainer().mainContext
        let record = try commitment(context)
        let later = try date("2026-01-03")
        let result = try MarkCommitmentPaidIntent.markPaid(commitmentID: record.id, today: later, accountingDay: 1, in: context)
        #expect(result?.date == (try date("2026-01-01")))
        #expect(try MarkCommitmentPaidIntent.markPaid(commitmentID: record.id, today: later, accountingDay: 1, in: context) == nil)
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).count == 1)
    }
}
