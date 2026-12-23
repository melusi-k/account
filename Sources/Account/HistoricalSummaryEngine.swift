import Foundation
import SwiftData

// #89 (slice 1): money and answers over completed periods, stated from the frozen record.
//
// The metric definitions live in docs/FIN-89-HISTORICAL-SUMMARY-CONTRACT.md and the names below
// follow them (M1 to M6). Three rules from that document are load-bearing here:
//
// - The source is the latest completed version of each period lineage, read through TrendsStore's
//   own selection so this cannot disagree with the insights screen about which version is the record.
// - Nothing reads the live register. A past period is described by what it was completed with.
// - An entry that carries no amount, or one whose amount cannot be read, is left out of the sum and
//   counted separately. It is never added as a zero.

/// One category's committed amount in one period, under the label it was completed with (M4).
struct HistoricalCategoryAmount: Equatable, Sendable, Identifiable {
    let categoryLabel: String
    let currencyCode: String
    let amount: Decimal
    let entryCount: Int

    var id: String { "\(currencyCode)|\(categoryLabel)" }
}

/// One completed period, reduced to the figures the contract defines.
struct HistoricalPeriodSummary: Equatable, Sendable, Identifiable {
    let periodStartISO: String
    let periodEndISO: String
    let versionNumber: Int
    /// M2: entries counted by answer, over the denominator below.
    let answers: AnswerCounts
    /// The denominator M2 is stated against: every entry in the version, answered or not.
    let entryCount: Int
    /// M3: committed amounts per currency. Currencies are never added together.
    let committedByCurrency: [String: Decimal]
    /// Entries left out of M3 because they carry no readable amount, stated rather than hidden.
    let entriesWithoutAmount: Int
    /// M4: the same amounts grouped by the frozen category label.
    let categories: [HistoricalCategoryAmount]
    /// FIN-14 slice 2 (#89): the income, expense and allocation totals this period was completed
    /// with, or nil when it was completed before totals were frozen. Nil is "not recorded", never
    /// zero, and the screen says so.
    var frozenTotals: FrozenPeriodTotalsV1?

    var id: String { "\(periodStartISO)|\(versionNumber)" }

    /// The currencies this period's committed figures are stated in, sorted so two periods can be
    /// compared for like-for-like without relying on dictionary order.
    var currencyCodes: [String] { committedByCurrency.keys.sorted() }
}

/// What a two-period comparison can say (M5, M6).
enum HistoricalComparison: Equatable, Sendable {
    /// The two periods hold the same currencies, so the difference is stated for each of them.
    case comparable(changes: [String: Decimal])
    /// They do not, and the reason is stated instead of a figure.
    case notComparable(reason: String)
    /// There is no earlier period to compare with.
    case noEarlierPeriod
}

/// Every completed period, oldest first, with the comparison rule applied.
struct HistoricalSummary: Equatable, Sendable {
    let periods: [HistoricalPeriodSummary]

    /// M1: how many periods are recorded. The honest denominator for "how much history there is".
    var periodsRecorded: Int { periods.count }

    /// M5/M6: the period at `index` against the one immediately before it, or why that cannot be
    /// stated. Only adjacent periods are ever compared, and only within the same currencies.
    func comparison(at index: Int) -> HistoricalComparison {
        guard periods.indices.contains(index) else { return .noEarlierPeriod }
        guard index > 0 else { return .noEarlierPeriod }
        let current = periods[index]
        let previous = periods[index - 1]
        guard current.currencyCodes == previous.currencyCodes else {
            let currentList = current.currencyCodes.joined(separator: ", ")
            let previousList = previous.currencyCodes.joined(separator: ", ")
            return .notComparable(
                reason: "This period is recorded in \(currentList) and the one before it in \(previousList), so the two are not like-for-like."
            )
        }
        var changes: [String: Decimal] = [:]
        for code in current.currencyCodes {
            changes[code] = (current.committedByCurrency[code] ?? 0) - (previous.committedByCurrency[code] ?? 0)
        }
        return .comparable(changes: changes)
    }
}

@MainActor
enum HistoricalSummaryEngine {
    /// Every completed period, oldest first, read from the latest completed version of each lineage.
    static func summary(in context: ModelContext) throws -> HistoricalSummary {
        let latest = try TrendsStore.latestCompletedVersions(in: context)
        var periods: [HistoricalPeriodSummary] = []
        for snapshot in latest {
            let snapshotID = snapshot.id
            let records = try context.fetch(FetchDescriptor<CompletedAccountEntrySnapshotRecord>(
                predicate: #Predicate { $0.snapshotID == snapshotID }
            ))
            periods.append(summarise(snapshot: snapshot, records: records))
        }
        // Oldest first, so "the period before it" means what it says. The lineage key breaks a tie
        // between two periods that start on the same day, which the accounting calendar should never
        // produce but which must not make the order depend on dictionary iteration.
        periods.sort {
            ($0.periodStartISO, $0.periodEndISO, $0.versionNumber)
                < ($1.periodStartISO, $1.periodEndISO, $1.versionNumber)
        }
        return HistoricalSummary(periods: periods)
    }

    /// The frozen totals, or nil when the period carries none or carries one this version cannot
    /// read. A payload that cannot be decoded is not stated as a figure: the screen says the totals
    /// are not recorded, which is true, rather than showing a number the record does not support.
    static func frozenTotals(from json: String?) -> FrozenPeriodTotalsV1? {
        guard let json, !json.isEmpty else { return nil }
        return try? FrozenPeriodTotalsV1.decode(json)
    }

    /// One period's figures, from its own frozen entries.
    static func summarise(
        snapshot: CompletedAccountSnapshotRecord,
        records: [CompletedAccountEntrySnapshotRecord]
    ) -> HistoricalPeriodSummary {
        var answers = AnswerCounts()
        var committed: [String: Decimal] = [:]
        var withoutAmount = 0
        var categoryTotals: [String: (label: String, code: String, amount: Decimal, count: Int)] = [:]

        for record in records {
            // An unreadable answer still counts in the denominator below: the entry exists, and a
            // denominator that quietly dropped it would overstate every count beside it.
            if let answer = AccountAnswer(rawValue: record.answerRawValue) {
                answers.add(answer)
            }

            guard
                let amountText = record.amountCanonical,
                let currencyCode = record.currencyCode,
                let amount = Decimal(string: amountText)
            else {
                withoutAmount += 1
                continue
            }

            committed[currencyCode, default: 0] += amount
            let key = "\(currencyCode)|\(record.categoryLabel)"
            let existing = categoryTotals[key]
            categoryTotals[key] = (
                label: record.categoryLabel,
                code: currencyCode,
                amount: (existing?.amount ?? 0) + amount,
                count: (existing?.count ?? 0) + 1
            )
        }

        let categories = categoryTotals.values
            .map { HistoricalCategoryAmount(categoryLabel: $0.label, currencyCode: $0.code, amount: $0.amount, entryCount: $0.count) }
            .sorted { ($0.currencyCode, $0.categoryLabel) < ($1.currencyCode, $1.categoryLabel) }

        return HistoricalPeriodSummary(
            periodStartISO: snapshot.periodStartDateISO,
            periodEndISO: snapshot.periodEndDateISO,
            versionNumber: snapshot.versionNumber,
            answers: answers,
            entryCount: records.count,
            committedByCurrency: committed,
            entriesWithoutAmount: withoutAmount,
            categories: categories,
            frozenTotals: frozenTotals(from: snapshot.frozenTotalsCanonicalJSON)
        )
    }
}
