import Foundation
import SwiftData

/// #89 (FIN-14 slice 2): the totals a completed period was closed with, frozen onto the period.
///
/// The contract (docs/FIN-89-HISTORICAL-SUMMARY-CONTRACT.md, section 4) names exactly this: income,
/// expense and allocation totals for a past period are not in the snapshot, so a screen that states
/// them would be reading the live register, which its rule 2 forbids. This is the storage that lets a
/// later screen state them from the period itself.
///
/// Rows, not one figure per kind. Rule 3 forbids cross-currency arithmetic, so a period that holds
/// money in two currencies states two rows rather than inventing a converted total. A row also carries
/// how many records it was summed from, so a screen can say what the figure rests on without walking
/// the entries again.
///
/// Versioned and canonical: `formatVersion` is what a later reader checks before decoding, and the JSON
/// is written with sorted keys so two devices produce the same bytes for the same totals.
struct FrozenPeriodTotalsV1: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case income
        case expense
        case allocation
    }

    struct Row: Codable, Equatable, Sendable {
        let kind: Kind
        let currencyCode: String
        /// The total as canonical text, so the stored figure is the figure that was stated.
        let amountCanonical: String
        /// How many records the total was summed from. Zero is a real zero: a period with no income
        /// records states income as zero, which is different from a period completed before this
        /// existed, where the whole payload is absent.
        let recordCount: Int
    }

    static let currentFormatVersion = 1

    let formatVersion: Int
    let periodStartISO: String
    let periodEndISO: String
    let rows: [Row]

    init(periodStartISO: String, periodEndISO: String, rows: [Row]) {
        self.formatVersion = Self.currentFormatVersion
        self.periodStartISO = periodStartISO
        self.periodEndISO = periodEndISO
        self.rows = rows
    }

    /// The row for one kind and currency, if the period recorded one.
    func row(_ kind: Kind, currencyCode: String) -> Row? {
        rows.first { $0.kind == kind && $0.currencyCode == currencyCode }
    }

    /// Every currency the period recorded a figure in, sorted so a screen's order never depends on
    /// dictionary iteration.
    var currencyCodes: [String] {
        Array(Set(rows.map(\.currencyCode))).sorted()
    }

    // MARK: Encoding

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    func canonicalJSON() throws -> String {
        let data = try Self.encoder().encode(self)
        guard let text = String(data: data, encoding: .utf8) else {
            throw FrozenPeriodTotalsError.encodingFailed
        }
        return text
    }

    static func decode(_ json: String) throws -> FrozenPeriodTotalsV1 {
        guard let data = json.data(using: .utf8) else {
            throw FrozenPeriodTotalsError.decodingFailed
        }
        let decoded = try JSONDecoder().decode(FrozenPeriodTotalsV1.self, from: data)
        guard decoded.formatVersion == currentFormatVersion else {
            throw FrozenPeriodTotalsError.unknownFormatVersion(decoded.formatVersion)
        }
        return decoded
    }
}

enum FrozenPeriodTotalsError: Error, Equatable {
    case encodingFailed
    case decodingFailed
    case unknownFormatVersion(Int)
}

// MARK: - Builder

/// Freezes a period's totals at completion (#89, contract section 4). Every figure and the record
/// count it carries come from one read of the period's own records, so a stated total can never rest
/// on a count taken somewhere else.
@MainActor
enum FrozenPeriodTotalsBuilder {
    /// The totals a period is closed with. A kind whose records could not all be read produces no
    /// rows at all: a total that leaves a record out is not a total, and a screen then says "not
    /// recorded" instead of stating a figure that is quietly smaller (contract rule 4).
    static func totals(
        period: AccountingPeriod,
        primaryCurrency: String? = nil,
        in context: ModelContext
    ) throws -> FrozenPeriodTotalsV1 {
        let actuals = try TransactionManagement.actuals(in: period, in: context)
        let budget = try BudgetManagement.budget(for: period, in: context)
        let allocated = try budget.map {
            try BudgetManagement.allocatedTotalsWithCounts(budgetID: $0.id, in: context)
        }

        // Every currency the period works in, so a period that recorded nothing still states the
        // money it plans with rather than saying nothing at all.
        var currencies = Set(actuals.currencyCodes)
        if let allocated { currencies.formUnion(allocated.totals.keys) }
        if let primaryCurrency, !primaryCurrency.isEmpty { currencies.insert(primaryCurrency) }

        // An unreadable row of unknown kind may be a receipt or an expense, so it makes both totals
        // unavailable rather than one of them wrong.
        let kindReadable = actuals.unreadableKindRowCount == 0
        let incomeReadable = kindReadable && actuals.unreadableIncomeRowCount == 0
        let expenseReadable = kindReadable && actuals.unreadableExpenseRowCount == 0
        let allocationReadable = (allocated?.unreadableRowCount ?? 0) == 0

        var rows: [FrozenPeriodTotalsV1.Row] = []
        for code in currencies.sorted() {
            if incomeReadable {
                rows.append(FrozenPeriodTotalsV1.Row(
                    kind: .income,
                    currencyCode: code,
                    amountCanonical: try RolloverManagement.canonicalText(
                        for: actuals.income[code] ?? 0,
                        currencyCode: code
                    ),
                    recordCount: actuals.incomeRowCount[code] ?? 0
                ))
            }
            if expenseReadable {
                rows.append(FrozenPeriodTotalsV1.Row(
                    kind: .expense,
                    currencyCode: code,
                    amountCanonical: try RolloverManagement.canonicalText(
                        for: actuals.expenses[code] ?? 0,
                        currencyCode: code
                    ),
                    recordCount: actuals.expenseRowCount[code] ?? 0
                ))
            }
            if allocationReadable, let allocated, let total = allocated.totals[code] {
                rows.append(FrozenPeriodTotalsV1.Row(
                    kind: .allocation,
                    currencyCode: code,
                    amountCanonical: try RolloverManagement.canonicalText(for: total, currencyCode: code),
                    recordCount: allocated.counts[code] ?? 0
                ))
            }
        }

        return FrozenPeriodTotalsV1(
            periodStartISO: period.startDate.iso8601,
            periodEndISO: period.endDate.iso8601,
            rows: rows
        )
    }
}
