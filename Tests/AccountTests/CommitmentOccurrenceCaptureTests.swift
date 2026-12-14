import Foundation
import SwiftData
import Testing
@testable import Account

/// #158: daily capture. Each test names a behaviour a person relies on when they answer "paid,
/// part paid or skipped" from the row they are looking at, and fails if that behaviour stops holding.
@MainActor
struct CommitmentOccurrenceCaptureTests {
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

    /// The occurrence states the app shows for a commitment in a period.
    private func states(
        _ context: ModelContext,
        _ record: CommitmentRecord,
        in period: AccountingPeriod
    ) throws -> [CommitmentOccurrenceState] {
        let pauses = try CommitmentManagement.storedPauseValues(for: record.id, in: context)
        let payments = try CommitmentPayments.linkedPayments(in: period, in: context)[record.id] ?? []
        return try CommitmentOccurrenceLedger.states(
            for: record, pauses: pauses, payments: payments, from: period.startDate, count: 12
        )
    }

    // MARK: Paid

    /// The whole occurrence, captured from the row: one register row, linked to the commitment, and
    /// the occurrence reads as paid.
    @Test func aFullPaymentSettlesTheOccurrence() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let rent = try commitment(context)
        let housing = try category(context, "Housing")

        let record = try CommitmentManagement.recordOccurrencePayment(
            commitmentID: rent.id,
            occurrenceOn: try date("2026-01-01"),
            amount: nil,
            financialCategoryID: housing.id,
            paidOn: try date("2026-01-01"),
            accountingDay: 1,
            in: context
        )

        #expect(record.kindRawValue == TransactionKind.expense.rawValue)
        let expectedAmount = try amount("1000.00")
        #expect(record.amount == expectedAmount)
        #expect(record.linkedCommitmentID == rent.id)
        #expect(record.categoryID == housing.id)

        let occurrence = try #require(try states(context, rent, in: january).first)
        #expect(occurrence.isPaid)
        #expect(occurrence.outstanding == 0)
    }

    /// A payment larger than the occurrence needs is refused rather than recorded: the register must
    /// never hold money this row cannot explain.
    @Test func aPaymentBeyondWhatTheOccurrenceNeedsIsRefused() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let housing = try category(context, "Housing")
        try CommitmentManagement.recordOccurrencePayment(
            commitmentID: rent.id,
            occurrenceOn: try date("2026-01-01"),
            amount: try amount("400"),
            financialCategoryID: housing.id,
            paidOn: try date("2026-01-02"),
            accountingDay: 1,
            in: context
        )

        #expect(throws: CommitmentOccurrenceCaptureError.amountBeyondOutstanding) {
            try CommitmentManagement.recordOccurrencePayment(
                commitmentID: rent.id,
                occurrenceOn: try date("2026-01-01"),
                amount: try amount("700"),
                financialCategoryID: housing.id,
                paidOn: try date("2026-01-03"),
                accountingDay: 1,
                in: context
            )
        }
    }

    /// Once the occurrence is covered, a second payment for it is refused instead of counting twice.
    @Test func aPaidOccurrenceRefusesASecondPayment() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let housing = try category(context, "Housing")
        try CommitmentManagement.recordOccurrencePayment(
            commitmentID: rent.id,
            occurrenceOn: try date("2026-01-01"),
            amount: nil,
            financialCategoryID: housing.id,
            paidOn: try date("2026-01-01"),
            accountingDay: 1,
            in: context
        )

        #expect(throws: CommitmentOccurrenceCaptureError.occurrenceAlreadyPaid) {
            try CommitmentManagement.recordOccurrencePayment(
                commitmentID: rent.id,
                occurrenceOn: try date("2026-01-01"),
                amount: try amount("100"),
                financialCategoryID: housing.id,
                paidOn: try date("2026-01-04"),
                accountingDay: 1,
                in: context
            )
        }
    }

    // MARK: Part paid

    /// A part payment records what was paid and leaves the rest of that same occurrence outstanding;
    /// a second payment for the remainder settles it.
    @Test func aPartPaymentLeavesTheRemainderOutstanding() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let rent = try commitment(context)
        let housing = try category(context, "Housing")

        try CommitmentManagement.recordOccurrencePayment(
            commitmentID: rent.id,
            occurrenceOn: try date("2026-01-01"),
            amount: try amount("400"),
            financialCategoryID: housing.id,
            paidOn: try date("2026-01-02"),
            accountingDay: 1,
            in: context
        )

        let partial = try #require(try states(context, rent, in: january).first)
        #expect(partial.isPartPaid)
        #expect(partial.outstanding == 600)

        try CommitmentManagement.recordOccurrencePayment(
            commitmentID: rent.id,
            occurrenceOn: try date("2026-01-01"),
            amount: try amount("600"),
            financialCategoryID: housing.id,
            paidOn: try date("2026-01-09"),
            accountingDay: 1,
            in: context
        )

        let settled = try #require(try states(context, rent, in: january).first)
        #expect(settled.isPaid)
        #expect(settled.outstanding == 0)
    }

    // MARK: The ledger

    /// The ledger allocates the period's payments oldest first, whatever wrote them. A single
    /// payment that covers two occurrences settles the first and part-pays the second, which is what
    /// the register produces when a person records one payment against a commitment for two months.
    /// The capture itself refuses to create such a payment for the occurrence it is aimed at, so this
    /// is the ledger's own rule, tested where it runs.
    @Test func paymentsSettleTheOldestOccurrenceFirst() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let rent = try commitment(context)
        let pauses = try CommitmentManagement.storedPauseValues(for: rent.id, in: context)
        let payment = CommitmentPayment(
            id: UUID(),
            dateISO: "2026-01-01",
            periodStartISO: "2026-01-01",
            amount: try amount("1500"),
            refundedAmount: 0
        )

        let occurrences = try CommitmentOccurrenceLedger.states(
            for: rent, pauses: pauses, payments: [payment], from: january.startDate, count: 12
        )
        let first = try #require(occurrences.first)
        let second = try #require(occurrences.dropFirst().first)
        let firstDate = try date("2026-01-01")
        let secondDate = try date("2026-02-01")
        #expect(first.date == firstDate)
        #expect(first.isPaid)
        #expect(first.outstanding == 0)
        #expect(second.date == secondDate)
        #expect(second.isPartPaid)
        #expect(second.settled == 500)
        #expect(second.outstanding == 500)
    }

    // MARK: Skipped

    /// A skipped occurrence takes no money: the row offers skip or restore, never a payment.
    @Test func aSkippedOccurrenceTakesNoPayment() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let rent = try commitment(context)
        let housing = try category(context, "Housing")

        try CommitmentManagement.skipOccurrence(
            commitmentID: rent.id,
            on: try date("2026-01-01"),
            today: try date("2026-01-01"),
            in: context
        )

        let occurrence = try #require(try states(context, rent, in: january).first)
        #expect(occurrence.isSkipped)

        #expect(throws: CommitmentOccurrenceCaptureError.occurrenceIsSkipped) {
            try CommitmentManagement.recordOccurrencePayment(
                commitmentID: rent.id,
                occurrenceOn: try date("2026-01-01"),
                amount: nil,
                financialCategoryID: housing.id,
                paidOn: try date("2026-01-01"),
                accountingDay: 1,
                in: context
            )
        }
    }

    // MARK: The register

    /// The capture is an ordinary register row: it lands in its financial category's actual, and it
    /// is counted once.
    @Test func theCaptureIsAnOrdinaryRegisterRow() throws {
        let context = try makeContainer().mainContext
        let january = try period(containing: "2026-01-15")
        let rent = try commitment(context)
        let housing = try category(context, "Housing")

        try CommitmentManagement.recordOccurrencePayment(
            commitmentID: rent.id,
            occurrenceOn: try date("2026-01-01"),
            amount: try amount("1000"),
            financialCategoryID: housing.id,
            paidOn: try date("2026-01-01"),
            accountingDay: 1,
            in: context
        )

        let actuals = try TransactionManagement.actuals(in: january, in: context)
        #expect(actuals.byCategory[housing.id]?["ZAR"] == 1000)
        #expect(actuals.expenses["ZAR"] == 1000)
        #expect(actuals.expenseCount == 1)
    }

    // MARK: Not an occurrence

    /// A date the commitment is not scheduled on is refused, so a capture can never invent a due
    /// date the schedule does not have.
    @Test func aDateThatIsNotAnOccurrenceIsRefused() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let housing = try category(context, "Housing")

        #expect(throws: CommitmentOccurrenceCaptureError.occurrenceNotScheduled) {
            try CommitmentManagement.recordOccurrencePayment(
                commitmentID: rent.id,
                occurrenceOn: try date("2026-01-15"),
                amount: nil,
                financialCategoryID: housing.id,
                paidOn: try date("2026-01-15"),
                accountingDay: 1,
                in: context
            )
        }
    }
}
