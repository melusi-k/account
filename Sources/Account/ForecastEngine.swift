import Foundation

/// One commitment as the forecast needs it: its schedule and the amount the user recorded.
struct ForecastCommitment: Equatable, Sendable {
    let id: UUID
    let name: String
    let categoryLabel: String
    let schedule: CommitmentSchedule
    let amount: DecimalAmount?
}

/// One scheduled occurrence. The amount is exactly what the user recorded on the commitment,
/// or nil when none was recorded.
struct ForecastItem: Equatable, Sendable, Identifiable {
    let commitmentID: UUID
    let commitmentName: String
    let categoryLabel: String
    let date: CivilDate
    let amount: DecimalAmount?

    var id: String { "\(commitmentID.uuidString)|\(date.iso8601)" }
}

/// The sum of recorded amounts in one currency. Never converted.
struct ForecastCurrencyTotal: Equatable, Sendable {
    let currencyCode: String
    let amount: Decimal
}

struct ForecastPeriod: Equatable, Sendable {
    let period: AccountingPeriod
    /// By date, then name (case-insensitive).
    let items: [ForecastItem]
    /// Only items with a recorded amount count, per currency, sorted by currency code.
    let totals: [ForecastCurrencyTotal]
}

/// Scheduled commitments for the coming accounting periods. This is what is scheduled, not a
/// prediction: dates come from the recurrence, activation, end and pause rules already used
/// for monthly accounts, and amounts are only those the user recorded. Nothing is inferred
/// from history, nothing is suggested, and nothing here is written to an account or snapshot.
enum ForecastEngine {
    /// The fixed horizon, in accounting periods: the one containing today and the next two.
    static let horizonPeriods = 3

    /// Occurrences on or after `today`, grouped by accounting period.
    static func forecast(
        commitments: [ForecastCommitment],
        today: CivilDate,
        accountingDay: Int,
        periodCount: Int = ForecastEngine.horizonPeriods
    ) throws -> [ForecastPeriod] {
        guard periodCount >= 1 else { return [] }
        var period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        var result: [ForecastPeriod] = []
        for index in 0..<periodCount {
            if index > 0 {
                period = try AccountingCalendarEngine.nextPeriod(after: period, accountingDay: accountingDay)
            }
            var items: [ForecastItem] = []
            for commitment in commitments {
                let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
                    for: commitment.schedule,
                    in: period
                )
                for date in dates where date >= today {
                    items.append(ForecastItem(
                        commitmentID: commitment.id,
                        commitmentName: commitment.name,
                        categoryLabel: commitment.categoryLabel,
                        date: date,
                        amount: commitment.amount
                    ))
                }
            }
            items.sort { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                let order = lhs.commitmentName.compare(rhs.commitmentName, options: [.caseInsensitive])
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.commitmentID.uuidString < rhs.commitmentID.uuidString
            }
            result.append(ForecastPeriod(period: period, items: items, totals: totals(of: items)))
        }
        return result
    }

    private static func totals(of items: [ForecastItem]) -> [ForecastCurrencyTotal] {
        var sums: [String: Decimal] = [:]
        for item in items {
            guard let amount = item.amount else { continue }
            sums[amount.currencyCode, default: 0] += amount.decimalValue
        }
        return sums
            .map { ForecastCurrencyTotal(currencyCode: $0.key, amount: $0.value) }
            .sorted { $0.currencyCode < $1.currencyCode }
    }
}
