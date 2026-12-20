import Foundation
import Testing
@testable import Account

/// #285 — the due line's rules, without a store or a screen.
///
/// The point of these is that the line says one thing plainly: which occurrence comes first, what it
/// is called, what it costs when that is known, and when it falls. A missing amount stays missing, a
/// week with nothing due shows nothing, and a behind occurrence leads because it is the one still owed
/// an answer.
struct DueThisWeekTests {
    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> CivilDate {
        try CivilDate(year: year, month: month, day: day)
    }

    private func occurrence(
        _ name: String,
        _ day: CivilDate,
        amount: String? = nil,
        code: String = "ZAR",
        behind: Bool = false
    ) throws -> DueOccurrence {
        DueOccurrence(
            commitmentID: UUID(),
            name: name,
            date: day,
            amount: amount.flatMap { try? DecimalAmount(value: $0, currencyCode: code) },
            isBehind: behind
        )
    }

    @Test func aWeekWithNothingDueHasNoLine() throws {
        #expect(DueThisWeekReader.summary(from: []) == nil)
    }

    @Test func theNearestUpcomingOccurrenceLeads() throws {
        let later = try occurrence("Insurance", date(2026, 12, 28), amount: "450.00")
        let nearer = try occurrence("Rent", date(2026, 12, 24), amount: "1200.00")

        let summary = try #require(DueThisWeekReader.summary(from: [later, nearer]))
        #expect(summary.next.name == "Rent")
        // Two occurrences are in scope, so the line carries the count as well.
        #expect(summary.line == "Next: Rent · ZAR 1200 · 24 Dec · 2 due this week")
    }

    @Test func aBehindOccurrenceLeadsEvenWhenALaterOneIsNearerToToday() throws {
        let behind = try occurrence("Water", date(2026, 12, 18), amount: "300.00", behind: true)
        let upcoming = try occurrence("Rent", date(2026, 12, 21), amount: "1200.00")

        let summary = try #require(DueThisWeekReader.summary(from: [upcoming, behind]))
        #expect(summary.next.name == "Water")
        #expect(summary.behindCount == 1)
        #expect(summary.line == "Overdue: Water · ZAR 300 · 18 Dec")
    }

    @Test func aCommitmentWithoutAnAmountOmitsTheFigureRatherThanShowingZero() throws {
        let noAmount = try occurrence("School fees", date(2026, 12, 24))

        let summary = try #require(DueThisWeekReader.summary(from: [noAmount]))
        #expect(summary.line == "Next: School fees · 24 Dec")
        #expect(summary.line.contains("ZAR") == false)
    }

    @Test func theCountsAppearOnlyWhenThereIsMoreThanOne() throws {
        let one = try occurrence("Rent", date(2026, 12, 24), amount: "1200.00")
        #expect(try #require(DueThisWeekReader.summary(from: [one])).line == "Next: Rent · ZAR 1200 · 24 Dec")

        let two = [one, try occurrence("Insurance", date(2026, 12, 26), amount: "450.00")]
        let summary = try #require(DueThisWeekReader.summary(from: two))
        #expect(summary.dueCount == 2)
        #expect(summary.line == "Next: Rent · ZAR 1200 · 24 Dec · 2 due this week")
    }

    @Test func behindAndDueAreCountedSeparatelyInTheLine() throws {
        let behind = try occurrence("Water", date(2026, 12, 18), amount: "300.00", behind: true)
        let due1 = try occurrence("Rent", date(2026, 12, 24), amount: "1200.00")
        let due2 = try occurrence("Insurance", date(2026, 12, 26), amount: "450.00")

        let summary = try #require(DueThisWeekReader.summary(from: [due1, due2, behind]))
        #expect(summary.behindCount == 1)
        #expect(summary.dueCount == 2)
        #expect(summary.line.contains("1 behind"))
        #expect(summary.line.contains("2 due this week"))
    }

    @Test func twoOccurrencesOnTheSameDateOrderByName() throws {
        let alpha = try occurrence("Alpha", date(2026, 12, 24), amount: "10.00")
        let beta = try occurrence("Beta", date(2026, 12, 24), amount: "20.00")

        let summary = try #require(DueThisWeekReader.summary(from: [beta, alpha]))
        #expect(summary.next.name == "Alpha")
    }

    @Test func theShortDateReadsTheWayTheLineShowsIt() throws {
        #expect(DueThisWeekSummary.shortDate(try date(2026, 1, 5)) == "5 Jan")
        #expect(DueThisWeekSummary.shortDate(try date(2026, 12, 31)) == "31 Dec")
    }
}
