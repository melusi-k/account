import Foundation

/// One answered commitment inside a completed period, reduced to what trends need.
struct TrendEntry: Equatable, Sendable {
    let commitmentID: UUID
    let commitmentName: String
    let categoryID: UUID
    let categoryLabel: String
    let answer: AccountAnswer
}

/// One completed accounting period. The caller passes the latest completed version of each
/// period lineage, so an amended period is counted once, as its authoritative version.
struct TrendPeriod: Equatable, Sendable {
    let periodStartDateISO: String
    let periodEndDateISO: String
    let versionNumber: Int
    let entries: [TrendEntry]
}

/// How many answers of each kind were recorded. Counts only: no percentages, scores or
/// streaks (PRD-001 section 5).
struct AnswerCounts: Equatable, Sendable {
    var kept = 0
    var partlyKept = 0
    var notKept = 0

    var total: Int { kept + partlyKept + notKept }

    mutating func add(_ answer: AccountAnswer) {
        switch answer {
        case .kept: kept += 1
        case .partlyKept: partlyKept += 1
        case .notKept: notKept += 1
        }
    }

    static func + (lhs: AnswerCounts, rhs: AnswerCounts) -> AnswerCounts {
        AnswerCounts(
            kept: lhs.kept + rhs.kept,
            partlyKept: lhs.partlyKept + rhs.partlyKept,
            notKept: lhs.notKept + rhs.notKept
        )
    }
}

struct CategoryTrend: Equatable, Sendable, Identifiable {
    let categoryID: UUID
    let categoryLabel: String
    let counts: AnswerCounts

    var id: UUID { categoryID }
}

struct PeriodTrend: Equatable, Sendable, Identifiable {
    let periodStartDateISO: String
    let periodEndDateISO: String
    let versionNumber: Int
    let counts: AnswerCounts
    let categories: [CategoryTrend]

    var id: String { periodStartDateISO }
}

/// A commitment's answers across the selected periods, oldest first. A commitment that did
/// not exist, or was not answered, in a period has no answer for it.
struct CommitmentTrend: Equatable, Sendable, Identifiable {
    struct PeriodAnswer: Equatable, Sendable {
        let periodStartDateISO: String
        let answer: AccountAnswer
    }

    let commitmentID: UUID
    let commitmentName: String
    let answers: [PeriodAnswer]
    let counts: AnswerCounts

    var id: UUID { commitmentID }
}

struct TrendsSummary: Equatable, Sendable {
    /// Newest period first.
    let periods: [PeriodTrend]
    /// Sorted by name, case-insensitively.
    let commitments: [CommitmentTrend]
    let totals: AnswerCounts

    var isEmpty: Bool { periods.isEmpty }
}

/// Pure trends over completed accounting periods. Reads values only; it never touches stored
/// accounts, so completed snapshots stay immutable (PRD-001 section 4).
enum TrendsEngine {
    /// Summarises the most recent `limit` periods. A `limit` below 1 yields an empty summary.
    /// Periods with the same start date are one period: the highest version wins.
    static func summary(of periods: [TrendPeriod], limit: Int) -> TrendsSummary {
        guard limit >= 1 else {
            return TrendsSummary(periods: [], commitments: [], totals: AnswerCounts())
        }
        let latestByStart = Dictionary(grouping: periods, by: \.periodStartDateISO)
            .compactMapValues { group in group.max { $0.versionNumber < $1.versionNumber } }
        let selected = latestByStart.values
            .sorted { $0.periodStartDateISO > $1.periodStartDateISO }
            .prefix(limit)

        var periodTrends: [PeriodTrend] = []
        var totals = AnswerCounts()
        for period in selected {
            var counts = AnswerCounts()
            var byCategory: [UUID: (label: String, counts: AnswerCounts)] = [:]
            for entry in period.entries {
                counts.add(entry.answer)
                var current = byCategory[entry.categoryID] ?? (entry.categoryLabel, AnswerCounts())
                current.counts.add(entry.answer)
                byCategory[entry.categoryID] = current
            }
            let categories = byCategory
                .map { CategoryTrend(categoryID: $0.key, categoryLabel: $0.value.label, counts: $0.value.counts) }
                .sorted { lhs, rhs in
                    let order = lhs.categoryLabel.compare(rhs.categoryLabel, options: [.caseInsensitive])
                    if order != .orderedSame { return order == .orderedAscending }
                    return lhs.categoryID.uuidString < rhs.categoryID.uuidString
                }
            periodTrends.append(PeriodTrend(
                periodStartDateISO: period.periodStartDateISO,
                periodEndDateISO: period.periodEndDateISO,
                versionNumber: period.versionNumber,
                counts: counts,
                categories: categories
            ))
            totals = totals + counts
        }

        return TrendsSummary(
            periods: periodTrends,
            commitments: commitmentTrends(from: Array(selected)),
            totals: totals
        )
    }

    private static func commitmentTrends(from selected: [TrendPeriod]) -> [CommitmentTrend] {
        var names: [UUID: String] = [:]
        var answers: [UUID: [CommitmentTrend.PeriodAnswer]] = [:]
        // Oldest first, so the name shown is the most recent one and answers read in order.
        for period in selected.sorted(by: { $0.periodStartDateISO < $1.periodStartDateISO }) {
            for entry in period.entries {
                names[entry.commitmentID] = entry.commitmentName
                answers[entry.commitmentID, default: []].append(
                    CommitmentTrend.PeriodAnswer(
                        periodStartDateISO: period.periodStartDateISO,
                        answer: entry.answer
                    )
                )
            }
        }
        return answers
            .map { id, list in
                var counts = AnswerCounts()
                for item in list { counts.add(item.answer) }
                return CommitmentTrend(
                    commitmentID: id,
                    commitmentName: names[id] ?? "",
                    answers: list,
                    counts: counts
                )
            }
            .sorted { lhs, rhs in
                let order = lhs.commitmentName.compare(rhs.commitmentName, options: [.caseInsensitive])
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.commitmentID.uuidString < rhs.commitmentID.uuidString
            }
    }
}
