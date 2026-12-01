import Foundation

/// Where a period's account stands. An empty period never creates a session, a reminder
/// or a Live Activity (Decisions 88-89, AC-020); a completed period's history is BL-05's
/// immutable snapshot.
enum MonthlyAccountAvailability: String, Equatable, Sendable {
    case empty
    case available
    case inProgress
    case completed
}

/// One row of the monthly walkthrough: an eligible commitment plus its saved answer.
struct WalkthroughEntry: Equatable, Sendable, Identifiable {
    let id: UUID
    let commitmentID: UUID
    let name: String
    let categoryID: UUID
    let categoryName: String
    let kind: CommitmentKind
    let createdAt: Date
    let dueDate: CivilDate?
    let eligibleOccurrenceDates: [CivilDate]
    let amountCanonical: String?
    let currencyCode: String?
    let isEnded: Bool
    let answer: AccountAnswer?
    let note: String?
    let lastSavedAt: Date?
}

/// The explicit decision a partly-kept once-off asks for (Decision 6, AC-023).
enum OnceOffPartlyKeptChoice: String, Equatable, Sendable {
    case carryForward
    case close
}

/// Pure monthly-account rules: eligibility for a period, presentation order, resume
/// position, the completion gate and the once-off carry-forward prompt. No SwiftUI and
/// no SwiftData, so every rule is deterministic and testable (AC-020-AC-024, AC-021b).
enum MonthlyAccountEngine {

    /// Eligible occurrence dates per commitment for the period, with empty results removed.
    /// Eligibility comes only from the BL-02 calendar engine (AC-021a): scheduled
    /// occurrences, activation dates, pause intervals, effective end dates and due dates.
    static func eligibleOccurrences(
        schedulesByCommitment: [UUID: CommitmentSchedule],
        in period: AccountingPeriod
    ) throws -> [UUID: [CivilDate]] {
        var result: [UUID: [CivilDate]] = [:]
        for (id, schedule) in schedulesByCommitment {
            let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: period)
            if !dates.isEmpty {
                result[id] = dates
            }
        }
        return result
    }

    /// The walkthrough follows the same sort preference as the commitments list
    /// (Decision 86); equal sort keys use the Decision 104 tie-break. Presentation
    /// order never changes eligibility (AC-021b, AC-048).
    static func orderedEntries(
        _ entries: [WalkthroughEntry],
        sort: CommitmentSortPreference
    ) -> [WalkthroughEntry] {
        let sortItems = entries.map {
            CommitmentSortItem(id: $0.id, name: $0.name, createdAt: $0.createdAt, dueDate: $0.dueDate)
        }
        let orderedIDs = CommitmentOrdering.sorted(sortItems, by: sort).map(\.id)
        let rank = Dictionary(uniqueKeysWithValues: orderedIDs.enumerated().map { ($0.element, $0.offset) })
        return entries.sorted { (rank[$0.id] ?? 0) < (rank[$1.id] ?? 0) }
    }

    /// The first unanswered position in presentation order, or entries.count when every
    /// entry is answered. This is where an unfinished account resumes after navigation,
    /// termination and relaunch (AC-022, Decision 87).
    static func resumeIndex(of entries: [WalkthroughEntry]) -> Int {
        entries.firstIndex { $0.answer == nil } ?? entries.count
    }

    /// The completion gate: every eligible commitment has an answer, and an empty account
    /// can never complete. Nothing is inferred, invented or silently defaulted; unanswered
    /// commitments keep the account open (AC-024, issue #11).
    static func canComplete(_ entries: [WalkthroughEntry]) -> Bool {
        !entries.isEmpty && entries.allSatisfy { $0.answer != nil }
    }

    /// A partly-kept once-off that is still active needs the explicit carry-forward-or-close
    /// decision (Decision 6, AC-023). An ended once-off is already resolved.
    static func requiresOnceOffDecision(_ entry: WalkthroughEntry) -> Bool {
        entry.kind == .onceOff && entry.answer == .partlyKept && !entry.isEnded
    }

    /// Inclusive period label, e.g. "31 Jan – 27 Feb" (AC-050). Date-only, so it is
    /// identical in every time zone (Decisions 102-103).
    static func periodLabel(_ period: AccountingPeriod) -> String {
        "\(dayMonth(period.startDate)) – \(dayMonth(period.endDate))"
    }

    /// Past and current periods that contain at least one eligible commitment, newest
    /// first. Missed periods stay available as unanswered accounts that can be completed
    /// later (Decision 16, AC-024); periods with nothing eligible are never listed, so no
    /// empty account or reminder can exist for them (Decision 88). Walking stops at the
    /// earliest date any commitment can matter, or `limit` periods back.
    static func accountablePeriods(
        schedulesByCommitment: [UUID: CommitmentSchedule],
        accountingDay: Int,
        through today: CivilDate,
        limit: Int = 24
    ) throws -> [AccountingPeriod] {
        guard !schedulesByCommitment.isEmpty,
              let earliestRelevant = schedulesByCommitment.values.compactMap(earliestRelevantDate).min() else {
            return []
        }
        var periods: [AccountingPeriod] = []
        var period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)
        while periods.count < limit {
            let eligible = try eligibleOccurrences(schedulesByCommitment: schedulesByCommitment, in: period)
            if !eligible.isEmpty {
                periods.append(period)
            }
            if period.endDate <= earliestRelevant {
                break
            }
            period = try AccountingCalendarEngine.period(
                containing: dayBefore(period.startDate),
                accountingDay: accountingDay
            )
        }
        return periods
    }

    /// The first date on which a commitment can ever be eligible: its due date for a
    /// once-off, or the earlier of its anchor and activation dates for a recurring one.
    private static func earliestRelevantDate(_ schedule: CommitmentSchedule) -> CivilDate? {
        switch schedule.kind {
        case let .onceOff(dueDate):
            return dueDate
        case let .recurring(anchorDate, _, _, activationDate):
            return min(anchorDate, activationDate)
        }
    }

    private static func dayBefore(_ date: CivilDate) throws -> CivilDate {
        if date.day > 1 {
            return try CivilDate(year: date.year, month: date.month, day: date.day - 1)
        }
        if date.month > 1 {
            let month = date.month - 1
            return try CivilDate(year: date.year, month: month, day: daysInMonth(month: month, year: date.year))
        }
        return try CivilDate(year: date.year - 1, month: 12, day: 31)
    }

    private static func daysInMonth(month: Int, year: Int) -> Int {
        switch month {
        case 2:
            let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return leap ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    private static let monthAbbreviations = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    private static func dayMonth(_ date: CivilDate) -> String {
        "\(date.day) \(monthAbbreviations[date.month - 1])"
    }
}
