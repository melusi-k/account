import Foundation
import SwiftData

/// What the commitments overview shows. Counts and dates only: no amounts, no percentages,
/// no scores. Nothing here is written anywhere.
struct OverviewSummary: Equatable, Sendable {
    /// The next scheduled items, soonest first, today or later.
    let nextDue: [ForecastItem]
    /// Commitments that have not ended.
    let activeCount: Int
    /// Active commitments currently paused (an open or current pause, not a single skipped occurrence).
    let pausedCount: Int
    let periodLabel: String
    /// Commitments with an occurrence in the current accounting period.
    let dueThisPeriod: Int
    /// Entries answered so far in this period's account. All of them once it is completed.
    let answeredThisPeriod: Int
    let periodIsCompleted: Bool
}

@MainActor
enum OverviewEngine {
    static let nextDueLimit = 3

    /// Periods and items arrive in date order, so the first items are the soonest.
    static func nextDue(from periods: [ForecastPeriod], limit: Int = OverviewEngine.nextDueLimit) -> [ForecastItem] {
        guard limit > 0 else { return [] }
        return Array(periods.flatMap(\.items).prefix(limit))
    }

    /// True when a pause covers `today`. A one-day pause that only skips one occurrence
    /// (P2-6) is not a pause of the commitment.
    static func isPaused(_ pauses: [PauseIntervalValue], on today: CivilDate) -> Bool {
        pauses.contains { pause in
            !RecurringOccurrences.isSkip(pause)
                && pause.startDate <= today
                && (pause.endDate.map { today < $0 } ?? true)
        }
    }
}

/// Reads the overview from stored data. Read-only.
@MainActor
enum OverviewStore {
    static func summary(
        today: CivilDate,
        accountingDay: Int,
        in context: ModelContext
    ) throws -> OverviewSummary {
        let active = try context.fetch(FetchDescriptor<CommitmentRecord>()).filter { !$0.isEnded }
        var paused = 0
        for commitment in active {
            let pauses = try CommitmentManagement.storedPauseValues(for: commitment.id, in: context)
            if OverviewEngine.isPaused(pauses, on: today) {
                paused += 1
            }
        }

        let periods = try ForecastStore.forecast(today: today, accountingDay: accountingDay, in: context)
        let overview = try MonthlyAccountStore.currentPeriodOverview(
            accountingDay: accountingDay,
            in: context,
            today: today
        )
        let due = try MonthlyAccountStore.eligibleSet(in: overview.period, in: context).count

        let answered: Int
        switch overview.availability {
        case .inProgress:
            answered = overview.answeredCount
        case .completed:
            answered = due
        case .empty, .available:
            answered = 0
        }

        return OverviewSummary(
            nextDue: OverviewEngine.nextDue(from: periods),
            activeCount: active.count,
            pausedCount: paused,
            periodLabel: overview.label,
            dueThisPeriod: due,
            answeredThisPeriod: answered,
            periodIsCompleted: overview.availability == .completed
        )
    }
}
