import Foundation
import Testing
@testable import Account

/// #89 slice 1: the historical summary screen's wording, tested without a simulator.
///
/// The screen can lie without a single figure being wrong, so these tests are about what a line says
/// beside its figure: the denominator a count is stated against, the currency a total belongs to, the
/// entries a total had to leave out, and the comparison that is refused instead of invented. The
/// numbers themselves are reconciled to their records in HistoricalSummaryTests.
@MainActor
struct HistoricalSummaryPresentationTests {
    /// A formatter with no locale in it, so a test states a figure the same way on any machine.
    private let plain: (Decimal, String) -> String = { value, code in "\(code) \(value)" }

    private func period(
        start: String = "2026-12-01",
        end: String = "2026-12-31",
        version: Int = 1,
        kept: Int = 0,
        partlyKept: Int = 0,
        notKept: Int = 0,
        entryCount: Int,
        committed: [String: Decimal] = [:],
        withoutAmount: Int = 0,
        categories: [HistoricalCategoryAmount] = []
    ) -> HistoricalPeriodSummary {
        HistoricalPeriodSummary(
            periodStartISO: start,
            periodEndISO: end,
            versionNumber: version,
            answers: AnswerCounts(kept: kept, partlyKept: partlyKept, notKept: notKept),
            entryCount: entryCount,
            committedByCurrency: committed,
            entriesWithoutAmount: withoutAmount,
            categories: categories
        )
    }

    private func presentation(_ periods: [HistoricalPeriodSummary]) -> HistoricalSummaryPresentation {
        HistoricalSummaryPresentation.make(from: HistoricalSummary(periods: periods), formatAmount: plain)
    }

    // MARK: M1

    @Test("How much history there is, is stated as a count of the periods recorded")
    func periodsRecordedIsStatedAsACount() {
        #expect(HistoricalSummaryPresentation.periodsRecordedLine(count: 0) == "No completed periods are recorded.")
        #expect(HistoricalSummaryPresentation.periodsRecordedLine(count: 1) == "1 period recorded.")
        #expect(HistoricalSummaryPresentation.periodsRecordedLine(count: 3) == "3 periods recorded.")
    }

    @Test("One row per recorded period, oldest first, each with its own label")
    func oneRowPerPeriod() {
        let screen = presentation([
            period(start: "2026-11-01", end: "2026-11-30", kept: 1, entryCount: 1),
            period(start: "2026-12-01", end: "2026-12-31", kept: 1, entryCount: 1)
        ])

        #expect(screen.periodsRecordedLine == "2 periods recorded.")
        #expect(screen.periods.count == 2)
        #expect(screen.periods[0].title.contains("Nov"))
        #expect(screen.periods[1].title.contains("Dec"))
    }

    // MARK: M2

    @Test("Answers are stated against the period's own denominator, never as a rate")
    func answersStateTheirDenominator() {
        let row = period(kept: 4, partlyKept: 1, notKept: 1, entryCount: 6)
        let line = HistoricalSummaryPresentation.answersLine(for: row)

        #expect(line == "4 kept, 1 partly kept, 1 not kept, of 6 entries")
        #expect(line.contains("%") == false)
    }

    @Test("A period whose entries were never answered still states its entries rather than an empty row")
    func anUnansweredPeriodStillStatesItsEntries() {
        let row = period(entryCount: 2)
        let line = HistoricalSummaryPresentation.answersLine(for: row)

        #expect(line == "0 kept, 0 partly kept, 0 not kept, of 2 entries")
    }

    @Test("A period with no entries says so, instead of stating counts over a denominator of zero")
    func anEmptyPeriodSaysSo() {
        #expect(HistoricalSummaryPresentation.answersLine(for: period(entryCount: 0)) == "No entries were recorded in this period.")
    }

    // MARK: M3

    @Test("Two currencies are two lines, and their sum is never stated")
    func currenciesAreNeverAddedTogether() {
        let row = period(kept: 3, entryCount: 3, committed: ["ZAR": 11_150, "USD": 20])
        let lines = HistoricalSummaryPresentation.committedLines(for: row, formatAmount: plain)

        #expect(lines == ["Committed in USD: USD 20", "Committed in ZAR: ZAR 11150"])
        #expect(lines.contains { $0.contains("11170") } == false)
    }

    @Test("An entry with no amount is disclosed and is not counted as zero")
    func anEntryWithoutAnAmountIsDisclosed() {
        let row = period(kept: 4, entryCount: 4, committed: ["ZAR": 11_150], withoutAmount: 1)
        let lines = HistoricalSummaryPresentation.committedLines(for: row, formatAmount: plain)

        #expect(lines == ["Committed in ZAR: ZAR 11150"])
        #expect(HistoricalSummaryPresentation.withoutAmountLine(for: row) == "1 entry has no amount, so it is not in the total above.")
    }

    @Test("A period where no entry carried an amount says that, rather than leaving the space empty")
    func noAmountsAtAllIsStated() {
        let row = period(kept: 2, entryCount: 2, withoutAmount: 2)
        let lines = HistoricalSummaryPresentation.committedLines(for: row, formatAmount: plain)

        #expect(lines == ["No committed amount is recorded for this period."])
        #expect(HistoricalSummaryPresentation.withoutAmountLine(for: row) == "2 entries have no amount, so they are not in the total above.")
    }

    @Test("A period where every entry carried an amount does not carry a line about missing amounts")
    func noNoiseWhenNothingIsMissing() {
        let row = period(kept: 1, entryCount: 1, committed: ["ZAR": 9500])
        #expect(HistoricalSummaryPresentation.withoutAmountLine(for: row) == nil)
    }

    // MARK: M4

    @Test("Category rows keep the label the period was completed with and reconcile to the period's total")
    func categoryRowsUseTheFrozenLabel() {
        let categories = [
            HistoricalCategoryAmount(categoryLabel: "Housing", currencyCode: "ZAR", amount: 9500, entryCount: 1),
            HistoricalCategoryAmount(categoryLabel: "Groceries", currencyCode: "ZAR", amount: 1200, entryCount: 1),
            HistoricalCategoryAmount(categoryLabel: "Transport", currencyCode: "ZAR", amount: 450, entryCount: 1)
        ]
        let row = period(kept: 3, entryCount: 3, committed: ["ZAR": 11_150], categories: categories)
        let lines = HistoricalSummaryPresentation.categoryLines(for: row, formatAmount: plain)

        #expect(lines == [
            "Groceries (ZAR): ZAR 1200",
            "Housing (ZAR): ZAR 9500",
            "Transport (ZAR): ZAR 450"
        ])
        // The rows reconcile to the period total, which is the point of stating them at all.
        #expect(categories.reduce(Decimal.zero) { $0 + $1.amount } == Decimal(11_150))
    }

    // MARK: M5, M6

    @Test("Two comparable periods state the difference and the period it is against")
    func comparablePeriodsStateTheChange() {
        let screen = presentation([
            period(start: "2026-11-01", end: "2026-11-30", kept: 2, entryCount: 2, committed: ["ZAR": 10_000]),
            period(start: "2026-12-01", end: "2026-12-31", kept: 3, entryCount: 3, committed: ["ZAR": 11_150])
        ])

        let line = screen.periods[1].comparisonLine
        #expect(line.hasPrefix("Compared with "))
        #expect(line.contains("Nov"))
        #expect(line.contains("ZAR 1150 more"))
        #expect(line.contains("%") == false)
    }

    @Test("A period that spent less states the difference the same way, without praise")
    func aSmallerFigureIsStatedNotPraised() {
        let screen = presentation([
            period(start: "2026-11-01", end: "2026-11-30", kept: 1, entryCount: 1, committed: ["ZAR": 10_000]),
            period(start: "2026-12-01", end: "2026-12-31", kept: 1, entryCount: 1, committed: ["ZAR": 8_500])
        ])

        let line = screen.periods[1].comparisonLine
        #expect(line.contains("ZAR 1500 less"))
        for word in ["good", "better", "great", "saved", "well done", "should"] {
            #expect(line.lowercased().contains(word) == false, "The comparison used the judgement word \(word).")
        }
    }

    @Test("An unchanged figure reads as unchanged, not as a zero difference")
    func anUnchangedFigureSaysUnchanged() {
        let screen = presentation([
            period(start: "2026-11-01", end: "2026-11-30", kept: 1, entryCount: 1, committed: ["ZAR": 10_000]),
            period(start: "2026-12-01", end: "2026-12-31", kept: 1, entryCount: 1, committed: ["ZAR": 10_000])
        ])

        #expect(screen.periods[1].comparisonLine.contains("ZAR unchanged"))
    }

    @Test("Periods in different currencies are refused with the reason, not compared")
    func differentCurrenciesAreRefused() {
        let screen = presentation([
            period(start: "2026-11-01", end: "2026-11-30", kept: 1, entryCount: 1, committed: ["ZAR": 10_000]),
            period(start: "2026-12-01", end: "2026-12-31", kept: 2, entryCount: 2, committed: ["ZAR": 11_150, "USD": 20])
        ])

        let line = screen.periods[1].comparisonLine
        #expect(line.contains("not like-for-like"))
        #expect(line.contains("USD, ZAR") || line.contains("ZAR, USD"))
        // No difference is stated at all: there is no honest one to state.
        #expect(line.contains("more than") == false)
        #expect(line.contains("less than") == false)
    }

    @Test("The first recorded period says there is nothing before it")
    func theFirstPeriodHasNoComparison() {
        let screen = presentation([
            period(kept: 1, entryCount: 1, committed: ["ZAR": 9500])
        ])

        #expect(screen.periods[0].comparisonLine == "This is the first recorded period, so there is nothing before it to compare with.")
    }

    // MARK: What the screen refuses to say

    @Test("The screen states what a completed record cannot answer, so silence is not read as zero")
    func theScreenStatesWhatItCannotSay() {
        let lines = HistoricalSummaryPresentation.notStatedLines.joined(separator: " ").lowercased()

        #expect(lines.contains("income"))
        #expect(lines.contains("expenses"))
        #expect(lines.contains("allocations"))
        #expect(lines.contains("currencies"))
        // It names the reason, not just the absence: the live register is never used to describe a past period.
        #expect(lines.contains("live register"))
    }

    @Test("No line on the screen grades the person or the period")
    func noJudgementWording() {
        let screen = presentation([
            period(start: "2026-11-01", end: "2026-11-30", kept: 2, partlyKept: 1, entryCount: 3, committed: ["ZAR": 10_000],
                   categories: [HistoricalCategoryAmount(categoryLabel: "Housing", currencyCode: "ZAR", amount: 10_000, entryCount: 1)]),
            period(start: "2026-12-01", end: "2026-12-31", kept: 1, partlyKept: 1, notKept: 1, entryCount: 3, committed: ["ZAR": 11_150],
                   categories: [HistoricalCategoryAmount(categoryLabel: "Housing", currencyCode: "ZAR", amount: 11_150, entryCount: 1)])
        ])

        var lines = [screen.periodsRecordedLine]
        for row in screen.periods {
            lines += [row.title, row.entryCountLine, row.answersLine, row.comparisonLine]
            lines += row.committedLines + row.categoryLines
            if let withoutAmountLine = row.withoutAmountLine { lines.append(withoutAmountLine) }
        }
        lines += HistoricalSummaryPresentation.notStatedLines
        let all = lines.joined(separator: " ").lowercased()

        for word in ["score", "streak", "grade", "bad", "good", "poor", "should", "must", "well done",
                     "irresponsible", "overspend", "warning", "careful", "failed", "success", "!", "improve"] {
            #expect(all.contains(word) == false, "The screen used the judgement word \(word).")
        }
    }

    @Test("Every period on the screen states its entry count once, so no figure is read against the wrong population")
    func everyPeriodStatesItsEntryCount() {
        let screen = presentation([
            period(start: "2026-11-01", end: "2026-11-30", kept: 1, entryCount: 1, committed: ["ZAR": 9500]),
            period(start: "2026-12-01", end: "2026-12-31", kept: 3, entryCount: 3, committed: ["ZAR": 11_150])
        ])

        #expect(screen.periods[0].entryCountLine == "1 entry in this period.")
        #expect(screen.periods[1].entryCountLine == "3 entries in this period.")
    }
}
