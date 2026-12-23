import Foundation

// #89 (slice 1): what the historical summary screen says, in one place, so the wording can be tested.
//
// The screen is the part of #89 that can lie without any number being wrong. A figure stated without
// its denominator reads as a rate; a currency quietly added to another reads as a total; a period
// with no completed record left as a blank reads as zero; and a comparison stated across two
// different currencies reads as like-for-like. Every sentence below exists to close one of those
// gaps, and the contract in docs/FIN-89-HISTORICAL-SUMMARY-CONTRACT.md is what each one follows.
//
// Two things this file deliberately does not have: a judgement about the figures (no score, streak,
// grade, verdict or advice), and any arithmetic the contract forbids (no percentage, no
// cross-currency total, no recomputation from the live register).

/// One period's lines, ready to be drawn. Numbers arrive already formatted, so the view has no
/// wording of its own and this type has no locale of its own.
struct HistoricalPeriodPresentation: Equatable, Identifiable, Sendable {
    let id: String
    /// The period, as the rest of the app labels it.
    let title: String
    /// M2: the counts, always stated against the period's own denominator.
    let answersLine: String
    /// M3: one line per currency. Never a combined figure, because there is no honest one.
    let committedLines: [String]
    /// The entries M3 could not include. Nil when every entry carried an amount, because a line
    /// saying "0 entries without an amount" would be noise, not disclosure.
    let withoutAmountLine: String?
    /// M4: the same amounts under the category label the period was completed with.
    let categoryLines: [String]
    /// M5/M6: the comparison with the period before this one, or why it cannot be stated.
    let comparisonLine: String
    /// The number of entries in the version, stated once so the category rows and the counts cannot
    /// be read as coming from different populations.
    let entryCountLine: String
    /// #89 slice 2: the totals the period was completed with, one line per kind and currency, or one
    /// line saying they are not recorded for this period.
    var totalsLines: [String] = []
}

/// The whole screen's content.
struct HistoricalSummaryPresentation: Equatable, Sendable {
    /// M1: how much history there is, stated before any figure so a short record is visible.
    let periodsRecordedLine: String
    let periods: [HistoricalPeriodPresentation]
    /// What slice 1 cannot state, said plainly rather than left as an empty space. Slice 2 is gated on
    /// the owner's decision to freeze income, expense and allocation totals into the snapshot.
    static let notStatedLines: [String] = [
        "Income, expenses and allocations are stated only where the period froze them. A period completed before that says so, and nothing is ever recomputed from the live register to fill the gap.",
        "Amounts in different currencies are never added together. Each currency is its own line, and two periods are compared only when they hold the same currencies."
    ]

    /// Builds the screen from the read model. `formatAmount` is injected so a test can state a figure
    /// without depending on the machine's locale.
    static func make(
        from summary: HistoricalSummary,
        formatAmount: (Decimal, String) -> String = { value, code in
            value.formatted(.currency(code: code))
        }
    ) -> HistoricalSummaryPresentation {
        HistoricalSummaryPresentation(
            periodsRecordedLine: periodsRecordedLine(count: summary.periodsRecorded),
            periods: summary.periods.indices.map { index in
                period(
                    summary.periods[index],
                    previous: index > 0 ? summary.periods[index - 1] : nil,
                    comparison: summary.comparison(at: index),
                    formatAmount: formatAmount
                )
            }
        )
    }

    /// M1, stated as a count of what is recorded rather than an implied longer record.
    static func periodsRecordedLine(count: Int) -> String {
        switch count {
        case 0: return "No completed periods are recorded."
        case 1: return "1 period recorded."
        default: return "\(count) periods recorded."
        }
    }

    private static func period(
        _ period: HistoricalPeriodSummary,
        previous: HistoricalPeriodSummary?,
        comparison: HistoricalComparison,
        formatAmount: (Decimal, String) -> String
    ) -> HistoricalPeriodPresentation {
        HistoricalPeriodPresentation(
            id: period.id,
            title: label(for: period),
            answersLine: answersLine(for: period),
            committedLines: committedLines(for: period, formatAmount: formatAmount),
            withoutAmountLine: withoutAmountLine(for: period),
            categoryLines: categoryLines(for: period, formatAmount: formatAmount),
            comparisonLine: comparisonLine(
                comparison,
                previous: previous,
                formatAmount: formatAmount
            ),
            entryCountLine: entryCountLine(for: period),
            totalsLines: totalsLines(for: period, formatAmount: formatAmount)
        )
    }

    /// M2. Counts and the denominator, nothing divided.
    static func answersLine(for period: HistoricalPeriodSummary) -> String {
        guard period.entryCount > 0 else { return "No entries were recorded in this period." }
        let answers = period.answers
        return "\(answers.kept) kept, \(answers.partlyKept) partly kept, \(answers.notKept) not kept, of \(period.entryCount) entries"
    }

    static func entryCountLine(for period: HistoricalPeriodSummary) -> String {
        period.entryCount == 1 ? "1 entry in this period." : "\(period.entryCount) entries in this period."
    }

    /// M3. One line per currency, in a stable order so two periods read the same way.
    static func committedLines(
        for period: HistoricalPeriodSummary,
        formatAmount: (Decimal, String) -> String
    ) -> [String] {
        guard !period.currencyCodes.isEmpty else {
            // Every entry in the period lacked a readable amount. Saying so is not the same as saying
            // nothing was committed, and an empty space here would read as zero.
            return ["No committed amount is recorded for this period."]
        }
        return period.currencyCodes.map { code in
            "Committed in \(code): \(formatAmount(period.committedByCurrency[code] ?? 0, code))"
        }
    }

    /// FIN-14 slice 2 (#89). One line per kind and currency, each stating what the figure rests on,
    /// or one line saying the period carries no totals. A period completed before totals were frozen
    /// is not given a zero in their place (contract rule 4).
    static func totalsLines(
        for period: HistoricalPeriodSummary,
        formatAmount: (Decimal, String) -> String
    ) -> [String] {
        guard let totals = period.frozenTotals else {
            return ["Income, expense and allocation totals are not recorded for this period. It was completed before they were frozen, and they are never recomputed from the live register."]
        }
        let codes = totals.currencyCodes
        guard !codes.isEmpty else {
            return ["No income, expense or allocation totals were recorded when this period was completed."]
        }
        var lines: [String] = []
        for code in codes {
            for kind in FrozenPeriodTotalsV1.Kind.allCases {
                guard let row = totals.row(kind, currencyCode: code) else { continue }
                let value = try? DecimalAmount(value: row.amountCanonical, currencyCode: code)
                let amountText = value.map { formatAmount($0.decimalValue, code) } ?? row.amountCanonical
                let label: String
                switch kind {
                case .income: label = "Income"
                case .expense: label = "Expense"
                case .allocation: label = "Allocated"
                }
                let records = row.recordCount == 1 ? "1 record" : "\(row.recordCount) records"
                lines.append("\(label) in \(code): \(amountText), from \(records)")
            }
        }
        return lines
    }

    /// The entries M3 had to leave out. Stated, never added as a zero.
    static func withoutAmountLine(for period: HistoricalPeriodSummary) -> String? {
        switch period.entriesWithoutAmount {
        case 0: return nil
        case 1: return "1 entry has no amount, so it is not in the total above."
        default: return "\(period.entriesWithoutAmount) entries have no amount, so they are not in the total above."
        }
    }

    /// M4. The category label as the period was completed with, which is why it is not looked up.
    static func categoryLines(
        for period: HistoricalPeriodSummary,
        formatAmount: (Decimal, String) -> String
    ) -> [String] {
        period.categories
            .sorted { ($0.currencyCode, $0.categoryLabel) < ($1.currencyCode, $1.categoryLabel) }
            .map { row in
                "\(row.categoryLabel) (\(row.currencyCode)): \(formatAmount(row.amount, row.currencyCode))"
            }
    }

    /// M5/M6. A difference, or the reason there is none. Never a percentage and never a grade.
    static func comparisonLine(
        _ comparison: HistoricalComparison,
        previous: HistoricalPeriodSummary?,
        formatAmount: (Decimal, String) -> String
    ) -> String {
        switch comparison {
        case .noEarlierPeriod:
            return "This is the first recorded period, so there is nothing before it to compare with."
        case .notComparable(let reason):
            return reason
        case .comparable(let changes):
            guard let previous else {
                return "This is the first recorded period, so there is nothing before it to compare with."
            }
            let previousLabel = label(for: previous)
            let parts = changes.keys.sorted().map { code -> String in
                let change = changes[code] ?? 0
                if change == 0 { return "\(code) unchanged" }
                let direction = change > 0 ? "more" : "less"
                let magnitude = change < 0 ? -change : change
                return "\(formatAmount(magnitude, code)) \(direction)"
            }
            return "Compared with \(previousLabel): " + parts.joined(separator: "; ") + "."
        }
    }

    /// The period, labelled the way the rest of the app labels one, and falling back to the stored
    /// dates when the record cannot be read as a period rather than dropping the row.
    static func label(for period: HistoricalPeriodSummary) -> String {
        guard let start = try? CivilDate(iso8601: period.periodStartISO),
              let end = try? CivilDate(iso8601: period.periodEndISO),
              let accountingPeriod = try? AccountingPeriod(startDate: start, endDate: end)
        else {
            return "\(period.periodStartISO) to \(period.periodEndISO)"
        }
        return MonthlyAccountEngine.periodLabel(accountingPeriod)
    }
}
