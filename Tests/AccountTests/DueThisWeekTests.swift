import Foundation
import SwiftData
import Testing
@testable import Account

/// #285 — the due line's rules, without a screen.
///
/// The point of these is that the line says one thing plainly: which occurrence comes first, what it
/// is called, what it still needs when that is known, and when it falls. A missing amount stays
/// missing, a week with nothing due shows nothing, and the surface is upcoming only: an overdue
/// occurrence belongs to the behind experience, and the line never names it.
@MainActor
struct DueThisWeekTests {
    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> CivilDate {
        try CivilDate(year: year, month: month, day: day)
    }

    private func occurrence(
        _ name: String,
        _ day: CivilDate,
        outstanding: String? = nil,
        code: String = "ZAR",
        behind: Bool = false
    ) throws -> DueOccurrence {
        DueOccurrence(
            commitmentID: UUID(),
            name: name,
            date: day,
            outstanding: outstanding.flatMap { try? DecimalAmount(value: $0, currencyCode: code) },
            isBehind: behind
        )
    }

    @Test func aWeekWithNothingDueHasNoLine() throws {
        #expect(DueThisWeekReader.summary(from: []) == nil)
    }

    @Test func theNearestUpcomingOccurrenceLeads() throws {
        let later = try occurrence("Insurance", date(2026, 12, 28), outstanding: "450.00")
        let nearer = try occurrence("Rent", date(2026, 12, 24), outstanding: "1200.00")

        let summary = try #require(DueThisWeekReader.summary(from: [later, nearer]))
        #expect(summary.next.name == "Rent")
        #expect(summary.line == "Next: Rent · ZAR 1200 · 24 Dec · and 1 more")
    }

    @Test func anOverdueOccurrenceNeverLeadsTheLine() throws {
        // The contract's surface is upcoming only: overdue stays in the behind experience. A caller
        // that passes a behind occurrence (the digest does) must not change what this line says.
        let behind = try occurrence("Water", date(2026, 12, 18), outstanding: "300.00", behind: true)
        let upcoming = try occurrence("Rent", date(2026, 12, 21), outstanding: "1200.00")

        let summary = try #require(DueThisWeekReader.summary(from: [upcoming, behind]))
        #expect(summary.next.name == "Rent")
        #expect(summary.dueCount == 1)
        #expect(summary.moreCount == 0)
        #expect(summary.line == "Next: Rent · ZAR 1200 · 21 Dec")
    }

    @Test func aLineOfOnlyOverdueOccurrencesSaysNothing() throws {
        let behind = try occurrence("Water", date(2026, 12, 18), outstanding: "300.00", behind: true)
        #expect(DueThisWeekReader.summary(from: [behind]) == nil)
    }

    @Test func aCommitmentWithoutAnAmountOmitsTheFigureRatherThanShowingZero() throws {
        let noAmount = try occurrence("School fees", date(2026, 12, 24))

        let summary = try #require(DueThisWeekReader.summary(from: [noAmount]))
        #expect(summary.line == "Next: School fees · 24 Dec")
        #expect(summary.line.contains("ZAR") == false)
    }

    @Test func theCountAppearsOnlyWhenThereIsMoreThanOneOccurrence() throws {
        let one = try occurrence("Rent", date(2026, 12, 24), outstanding: "1200.00")
        #expect(try #require(DueThisWeekReader.summary(from: [one])).line == "Next: Rent · ZAR 1200 · 24 Dec")

        let two = [one, try occurrence("Insurance", date(2026, 12, 26), outstanding: "450.00")]
        let summary = try #require(DueThisWeekReader.summary(from: two))
        #expect(summary.dueCount == 2)
        #expect(summary.moreCount == 1)
        #expect(summary.line == "Next: Rent · ZAR 1200 · 24 Dec · and 1 more")
    }

    @Test func twoInstalmentsOfOneBillReadAsTwoOccurrences() throws {
        // Same commitment, two dates: the count is occurrences, not commitment definitions.
        let id = UUID()
        let first = DueOccurrence(
            commitmentID: id,
            name: "Rent",
            date: try date(2026, 12, 24),
            outstanding: try DecimalAmount(value: "600", currencyCode: "ZAR"),
            isBehind: false
        )
        let second = DueOccurrence(
            commitmentID: id,
            name: "Rent",
            date: try date(2026, 12, 31),
            outstanding: try DecimalAmount(value: "600", currencyCode: "ZAR"),
            isBehind: false
        )

        let summary = try #require(DueThisWeekReader.summary(from: [second, first]))
        #expect(summary.dueCount == 2)
        #expect(summary.line.hasSuffix("and 1 more"))
    }

    @Test func twoOccurrencesOnTheSameDateOrderByTheLargerOutstandingFirst() throws {
        let smaller = try occurrence("Alpha", date(2026, 12, 24), outstanding: "10.00")
        let larger = try occurrence("Beta", date(2026, 12, 24), outstanding: "20.00")

        let summary = try #require(DueThisWeekReader.summary(from: [smaller, larger]))
        #expect(summary.next.name == "Beta")
    }

    @Test func twoCurrenciesOnTheSameDateFallBackToTheNameRatherThanGuessing() throws {
        // Without a conversion in hand there is no honest way to say which is bigger, so the order is
        // the deterministic one the contract names for an unavailable rate.
        let dollars = try occurrence("Zebra", date(2026, 12, 24), outstanding: "5.00", code: "USD")
        let rand = try occurrence("Alpha", date(2026, 12, 24), outstanding: "900.00", code: "ZAR")

        let summary = try #require(DueThisWeekReader.summary(from: [dollars, rand]))
        #expect(summary.next.name == "Alpha")
    }

    @Test func anEqualOutstandingOnTheSameDateOrdersByName() throws {
        let alpha = try occurrence("Alpha", date(2026, 12, 24), outstanding: "10.00")
        let beta = try occurrence("Beta", date(2026, 12, 24), outstanding: "10.00")

        let summary = try #require(DueThisWeekReader.summary(from: [beta, alpha]))
        #expect(summary.next.name == "Alpha")
    }

    @Test func theShortDateReadsTheWayTheLineShowsIt() throws {
        #expect(DueThisWeekSummary.shortDate(try date(2026, 1, 5)) == "5 Jan")
        #expect(DueThisWeekSummary.shortDate(try date(2026, 12, 31)) == "31 Dec")
    }

    // MARK: - What an occurrence still needs

    @Test func anUnknownAmountStaysUnknown() {
        #expect(DueThisWeekReader.outstanding(nil, settled: 0) == nil)
    }

    @Test func aFullySettledOccurrenceHasNothingOutstanding() throws {
        let amount = try DecimalAmount(value: "300", currencyCode: "ZAR")
        #expect(DueThisWeekReader.outstanding(amount, settled: 300) == nil)
        #expect(DueThisWeekReader.outstanding(amount, settled: 400) == nil)
    }

    @Test func aPartPaidOccurrenceCarriesTheRemainderNotTheOriginalAmount() throws {
        let amount = try DecimalAmount(value: "300", currencyCode: "ZAR")
        let outstanding = try #require(DueThisWeekReader.outstanding(amount, settled: 100))
        #expect(outstanding.canonicalValue == "200")
        #expect(outstanding.currencyCode == "ZAR")
    }

    // MARK: - The window and the store

    private func makeContainer() throws -> ModelContainer {
        let container = try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        TestContainerKeeper.hold(container)
        return container
    }

    private func seedOnceOff(
        named name: String,
        amount: String,
        due: CivilDate,
        in context: ModelContext
    ) throws {
        try CommitmentManagement.seedStarterCategoriesIfNeeded(in: context)
        let category = try #require(context.fetch(FetchDescriptor<CategoryRecord>()).first)
        var draft = CommitmentDraft()
        draft.name = name
        draft.categoryID = category.id
        draft.kind = .onceOff
        draft.amountText = amount
        draft.currencyCode = "ZAR"
        draft.onceOffDueDate = due
        let validated = try #require(CommitmentDraftValidation.validated(draft))
        _ = try CommitmentManagement.createCommitment(validated, accountingDay: 1, in: context)
        try context.save()
    }

    @Test @MainActor func aOnceOffCommitmentInsideTheWindowIsDueAndOneOnTheEighthDateIsNot() throws {
        // Seven dates counting today: today through today + 6. The eighth date is outside, and a
        // once-off commitment used to be ignored by this reader entirely.
        let container = try makeContainer()
        let context = container.mainContext
        let today = try date(2026, 12, 21)
        try seedOnceOff(named: "Car service", amount: "900", due: try date(2026, 12, 27), in: context)
        try seedOnceOff(named: "Too far", amount: "500", due: try date(2026, 12, 28), in: context)

        let found = try DueThisWeekReader.occurrences(in: context, from: today, accountingDay: 1)
        let names = found.map(\.name)
        #expect(names.contains("Car service"))
        #expect(!names.contains("Too far"))
    }

    @Test @MainActor func todayItselfIsInsideTheWindow() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let today = try date(2026, 12, 21)
        try seedOnceOff(named: "Due today", amount: "100", due: today, in: context)

        let found = try DueThisWeekReader.occurrences(in: context, from: today, accountingDay: 1)
        #expect(found.map(\.name).contains("Due today"))
    }

    @Test @MainActor func anOverdueOccurrenceIsLeftToTheBehindSurfaceUnlessTheDigestAsks() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let today = try date(2026, 12, 21)
        try seedOnceOff(named: "Last week", amount: "250", due: try date(2026, 12, 18), in: context)

        let upcomingOnly = try DueThisWeekReader.occurrences(in: context, from: today, accountingDay: 1)
        #expect(!upcomingOnly.map(\.name).contains("Last week"))

        let withBehind = try DueThisWeekReader.occurrences(
            in: context,
            from: today,
            accountingDay: 1,
            includingBehind: true
        )
        let behind = try #require(withBehind.first { $0.name == "Last week" })
        #expect(behind.isBehind)
    }
}
