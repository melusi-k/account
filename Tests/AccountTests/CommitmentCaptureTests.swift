import Foundation
import SwiftData
import Testing
@testable import Account

/// #158: daily capture from the row and the detail. Each test names a behaviour a person relies on
/// when they answer "paid, part paid or skipped" where the occurrence is, and fails if it stops
/// holding. The engine's own arithmetic is covered in `CommitmentOccurrenceCaptureTests`; these
/// cover what the control offers and where the money lands.
@MainActor
struct CommitmentCaptureTests {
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

    private func category(_ context: ModelContext, _ name: String) throws -> CategoryRecord {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let all = try context.fetch(FetchDescriptor<CategoryRecord>())
        if let match = all.first(where: { $0.name == name }) { return match }
        throw CommitmentManagementError.categoryNotFound
    }

    @discardableResult
    private func commitment(
        _ context: ModelContext,
        name: String = "Rent",
        categoryName: String = "Household",
        firstDue: String = "2026-01-01",
        amountText: String = "1000.00",
        currencyCode: String = "ZAR",
        kind: CommitmentKind = .recurring
    ) throws -> CommitmentRecord {
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = try category(context, categoryName).id
        draft.kind = kind
        if kind == .onceOff {
            draft.onceOffDueDate = try date(firstDue)
        } else {
            draft.recurringFirstDueDate = try date(firstDue)
            draft.recurringActivationDate = try date(firstDue)
            draft.recurringFrequency = .monthly
        }
        draft.amountText = amountText
        draft.currencyCode = currencyCode
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        let record = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
        return record
    }

    private func offers(
        _ context: ModelContext,
        today: String,
        accountingDay: Int = 1
    ) throws -> [UUID: CommitmentCaptureOffer] {
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
        return try CommitmentCapture.offers(
            commitments: commitments,
            accountingDay: accountingDay,
            today: try date(today),
            in: context
        )
    }

    // MARK: What a row offers

    /// A due occurrence is offered once its day has arrived.
    @Test func aDueOccurrenceIsOfferedOnItsDay() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)

        let offers = try offers(context, today: "2026-01-01")
        let offer = try #require(offers[rent.id])
        #expect(offer.date == (try date("2026-01-01")))
        #expect(offer.amount == (try amount("1000.00")))
        #expect(offer.canRecordPayment)
        #expect(offer.canSkip)
    }

    /// An occurrence that has not arrived yet is not offered: there is nothing to answer.
    @Test func anOccurrenceBeforeItsDayIsNotOffered() throws {
        let context = try makeContainer().mainContext
        _ = try commitment(context)

        let offers = try offers(context, today: "2025-12-20")
        #expect(offers.isEmpty)
    }

    /// An occurrence behind us can be answered with money but not skipped: the existing skip only
    /// removes a day that has not passed.
    @Test func aPastOccurrenceOffersPaymentButNotSkip() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)

        let offer = try #require(try offers(context, today: "2026-01-05")[rent.id])
        #expect(offer.date == (try date("2026-01-01")))
        #expect(offer.canRecordPayment)
        #expect(!offer.canSkip)
    }

    /// A commitment with no amount cannot record "the occurrence's amount". With no amount there is
    /// no currency either, so there is nothing to record a part payment in and only the skip is
    /// offered.
    @Test func aCommitmentWithNoAmountOffersNoPaidAnswer() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, amountText: "")

        let offer = try #require(try offers(context, today: "2026-01-01")[rent.id])
        #expect(!offer.canRecordPayment)
        #expect(!offer.canRecordPartPayment)
        #expect(offer.canSkip)
    }

    // MARK: Applying the answers

    @Test func onceOffAppearsOnlyWhenDueAndDoesNotOfferRecurringSkip() throws {
        let context = try makeContainer().mainContext
        let bill = try commitment(context, firstDue: "2026-01-31", kind: .onceOff)
        #expect(try offers(context, today: "2026-01-30")[bill.id] == nil)
        for day in ["2026-01-31", "2026-02-01"] {
            let offer = try #require(try offers(context, today: day)[bill.id])
            #expect(offer.date == (try date("2026-01-31")))
            #expect(offer.canRecordPayment)
            #expect(offer.canRecordPartPayment)
            #expect(!offer.canSkip)
        }
    }

    @Test func aLateRecurringPaymentUsesTheDateItIsLogged() throws {
        let context = try makeContainer().mainContext
        let bill = try commitment(context, firstDue: "2026-01-01")
        let offer = try #require(try offers(context, today: "2026-01-07")[bill.id])
        #expect(offer.date == (try date("2026-01-01")))
        let result = CommitmentCapture.capture(.paid, offer: offer, accountingDay: 1, today: try date("2026-01-07"), in: context)
        #expect(result == .recorded(.paid, commitmentName: "Rent"))
        let expense = try #require(try context.fetch(FetchDescriptor<TransactionRecord>()).first)
        #expect(expense.dateISO == "2026-01-07")
        #expect(expense.linkedCommitmentID == bill.id)
        #expect(try offers(context, today: "2026-01-07")[bill.id] == nil)
    }

    @Test func aOnceOffCanBePartPaidAndSettledAcrossPeriodsWithoutCountingTwice() throws {
        let context = try makeContainer().mainContext
        let bill = try commitment(context, firstDue: "2026-01-31", kind: .onceOff)
        let february = try date("2026-02-02")
        let march = try date("2026-03-03")
        let original = try #require(try offers(context, today: february.iso8601)[bill.id])
        let partial = CommitmentCaptureAnswer.partPaid(try amount("400.00"))
        let partResult = CommitmentCapture.capture(partial, offer: original, accountingDay: 1, today: february, in: context)
        #expect(partResult == .recorded(partial, commitmentName: "Rent"))

        let detail = try #require(try CommitmentCapture.states(for: bill, accountingDay: 1, today: march, count: 3, in: context).first)
        #expect(detail.date == original.date)
        #expect(detail.isPartPaid)
        #expect(detail.outstanding == 600)
        let remainder = try #require(try offers(context, today: march.iso8601)[bill.id])
        #expect(remainder.date == original.date)
        let paid = CommitmentCapture.capture(.paid, offer: remainder, accountingDay: 1, today: march, in: context)
        #expect(paid == .recorded(.paid, commitmentName: "Rent"))

        let rows = try context.fetch(FetchDescriptor<TransactionRecord>()).sorted { $0.dateISO < $1.dateISO }
        #expect(rows.map(\.dateISO) == ["2026-02-02", "2026-03-03"])
        #expect(rows.map(\.periodStartISO) == ["2026-02-01", "2026-03-01"])
        #expect(rows.map { $0.amount?.canonicalValue } == ["400", "600"])
        #expect(rows.allSatisfy { $0.linkedCommitmentID == bill.id })
        #expect(bill.dueDateISO == "2026-01-31", "Logging later does not move the original occurrence.")
        #expect(try offers(context, today: march.iso8601)[bill.id] == nil)
        let afterPayment = try #require(try CommitmentCapture.states(for: bill, accountingDay: 1, today: march, count: 3, in: context).first)
        #expect(afterPayment.isPaid)
        let duplicate = CommitmentCapture.capture(.paid, offer: remainder, accountingDay: 1, today: march, in: context)
        guard case .refused = duplicate else {
            Issue.record("A stale once-off offer accepted another payment after settlement.")
            return
        }
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).count == 2)
    }


    /// Paid records the occurrence's amount, linked to the commitment, and the row stops offering a
    /// paid answer for it.
    @Test func paidRecordsTheOccurrenceAndLeavesNothingToAnswer() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let offer = try #require(try offers(context, today: "2026-01-01")[rent.id])

        let outcome = CommitmentCapture.capture(
            .paid,
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )
        #expect(outcome == .recorded(.paid, commitmentName: "Rent"))

        let rows = try context.fetch(FetchDescriptor<TransactionRecord>())
        let row = try #require(rows.first)
        #expect(row.linkedCommitmentID == rent.id)
        #expect(row.amount == (try amount("1000.00")))
        #expect(row.dateISO == "2026-01-01")

        let after = try offers(context, today: "2026-01-01")
        #expect(after[rent.id] == nil)
    }

    /// Part paid records what was entered and leaves the rest outstanding on the same occurrence.
    @Test func partPaidKeepsTheRemainderOutstanding() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let offer = try #require(try offers(context, today: "2026-01-01")[rent.id])

        let outcome = CommitmentCapture.capture(
            .partPaid(try amount("400.00")),
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )
        #expect(outcome == .recorded(.partPaid(try amount("400.00")), commitmentName: "Rent"))

        let after = try #require(try offers(context, today: "2026-01-01")[rent.id])
        #expect(after.settled == (try amount("400.00")).decimalValue)
        #expect(after.outstanding == (try amount("600.00")).decimalValue)
        #expect(after.date == offer.date)
    }

    /// Skipped uses the existing skip: the occurrence leaves the schedule, is not counted as missed,
    /// and can be restored.
    @Test func skippedLeavesTheScheduleAndRestores() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let offer = try #require(try offers(context, today: "2026-01-01")[rent.id])

        let outcome = CommitmentCapture.capture(
            .skipped,
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )
        #expect(outcome == .recorded(.skipped, commitmentName: "Rent"))

        let states = try CommitmentCapture.states(
            for: rent,
            accountingDay: 1,
            today: try date("2026-01-01"),
            count: 3,
            in: context
        )
        #expect(states.first?.isSkipped == true)
        #expect(try offers(context, today: "2026-01-01")[rent.id] == nil)

        try CommitmentManagement.restoreOccurrence(
            commitmentID: rent.id,
            on: try date("2026-01-01"),
            in: context
        )
        let restored = try #require(try offers(context, today: "2026-01-01")[rent.id])
        #expect(restored.date == (try date("2026-01-01")))
    }

    /// The payment lands in the register under the commitment's own category, so the account reads
    /// it in the same category the commitment is filed under.
    @Test func thePaymentRecordsUnderTheCommitmentsCategory() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context, categoryName: "Household")
        let offer = try #require(try offers(context, today: "2026-01-01")[rent.id])

        _ = CommitmentCapture.capture(
            .paid,
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )

        let row = try #require(try context.fetch(FetchDescriptor<TransactionRecord>()).first)
        let categoryID = try #require(row.categoryID)
        let name = try #require(try FinancialCategoryManagement.label(for: categoryID, in: context))
        #expect(name == "Household")
    }

    /// Two captures against the same occurrence cannot both count: the second is refused and the
    /// register still holds one payment.
    @Test func aSecondPaidAnswerIsRefused() throws {
        let context = try makeContainer().mainContext
        let rent = try commitment(context)
        let offer = try #require(try offers(context, today: "2026-01-01")[rent.id])
        _ = CommitmentCapture.capture(
            .paid,
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )

        let second = CommitmentCapture.capture(
            .paid,
            offer: offer,
            accountingDay: 1,
            today: try date("2026-01-01"),
            in: context
        )
        guard case .refused = second else {
            Issue.record("A second paid answer was accepted for an occurrence that is already covered.")
            return
        }
        #expect(try context.fetch(FetchDescriptor<TransactionRecord>()).count == 1)
        _ = rent
    }
}
