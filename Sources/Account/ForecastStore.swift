import Foundation
import SwiftData

/// Reads stored commitments into `ForecastCommitment` values and runs `ForecastEngine`.
/// Read-only: nothing here inserts, edits or deletes a stored record.
@MainActor
enum ForecastStore {
    static func forecast(
        today: CivilDate,
        accountingDay: Int,
        in context: ModelContext
    ) throws -> [ForecastPeriod] {
        let commitments = try context.fetch(FetchDescriptor<CommitmentRecord>())
        let categories = try context.fetch(FetchDescriptor<CategoryRecord>())
        let categoryNames = Dictionary(categories.map { ($0.id, $0.name) }) { first, _ in first }
        let schedules = try MonthlyAccountStore.schedulesByCommitment(in: context)

        let inputs = commitments.compactMap { record -> ForecastCommitment? in
            guard let schedule = schedules[record.id] else { return nil }
            var amount: DecimalAmount?
            if let value = record.amountCanonical, let code = record.currencyCode {
                amount = try? DecimalAmount(value: value, currencyCode: code)
            }
            return ForecastCommitment(
                id: record.id,
                name: record.name,
                categoryLabel: categoryNames[record.categoryID] ?? "",
                schedule: schedule,
                amount: amount
            )
        }
        return try ForecastEngine.forecast(
            commitments: inputs,
            today: today,
            accountingDay: accountingDay
        )
    }
}
