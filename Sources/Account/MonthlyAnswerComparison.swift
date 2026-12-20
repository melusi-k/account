import Foundation
import SwiftData

/// #287 — how much of this period has an answer, against the period before it.
///
/// Two rules make this honest rather than a score:
///
/// 1. Only an explicit saved answer counts. Recording a payment is not answering the month, so a
///    payment never moves this figure.
/// 2. Each period is counted against its own eligible set, and both denominators are always stated.
///    "Answered 3 of 7, last period 5 of 9" cannot be read as a like-for-like percentage, and there is
///    deliberately no percentage, score, streak or verdict anywhere in this file.
///
/// While the period is open the counts are live and recomputed from the working account. Once the
/// period is completed they come from its frozen snapshot and never move again, including through an
/// amendment, which is history the person chose to change.

/// One period's answer counts.
struct MonthlyAnswerCounts: Equatable, Sendable {
    /// Entries with an explicit saved answer.
    let answered: Int
    /// Entries in this period's own eligible set.
    let eligible: Int

    /// The items with no answer yet. Never inferred, never filled in.
    var unanswered: Int { max(0, eligible - answered) }
}

/// The comparison line and the facts behind it.
struct MonthlyAnswerComparison: Equatable, Sendable {
    let current: MonthlyAnswerCounts
    /// Nil when the period before this one has no completed account to compare against.
    let previous: MonthlyAnswerCounts?
    /// True when the current counts come from a completed snapshot rather than the live account.
    let isFrozen: Bool

    /// The one line. Both denominators are stated whenever a previous period exists, so differing
    /// denominators are visible rather than implied away.
    var line: String {
        var text = "Answered \(current.answered) of \(current.eligible)"
        if let previous, previous.eligible > 0 {
            text += " · last period \(previous.answered) of \(previous.eligible)"
        }
        return text
    }
}

@MainActor
enum MonthlyAnswerComparisonReader {
    /// The comparison for the period containing `today`, or nil when the period has no entries at all
    /// and there is nothing to say.
    static func comparison(
        in context: ModelContext,
        from today: CivilDate,
        accountingDay: Int
    ) throws -> MonthlyAnswerComparison? {
        let period = try AccountingCalendarEngine.period(containing: today, accountingDay: accountingDay)

        let current: MonthlyAnswerCounts?
        let isFrozen: Bool
        if let snapshot = try completedSnapshot(for: period, in: context) {
            let rows = try AccountHistoryStore.snapshotEntries(snapshotID: snapshot.id, in: context)
            current = counts(answers: rows.map(\.answerRawValue))
            isFrozen = true
        } else if let account = try workingAccount(for: period, in: context) {
            let accountID = account.id
            let rows = try context.fetch(FetchDescriptor<WorkingAccountEntryRecord>(
                predicate: #Predicate { $0.workingAccountID == accountID }
            ))
            current = counts(answers: rows.map(\.answerRawValue))
            isFrozen = false
        } else {
            current = nil
            isFrozen = false
        }

        guard let current, current.eligible > 0 else { return nil }

        return MonthlyAnswerComparison(
            current: current,
            previous: try previousCounts(before: period, accountingDay: accountingDay, in: context),
            isFrozen: isFrozen
        )
    }

    /// The counts for the accounting period immediately before `period`, and only that one: a gap of
    /// two or more periods is not "last period" and is not compared.
    private static func previousCounts(
        before period: AccountingPeriod,
        accountingDay: Int,
        in context: ModelContext
    ) throws -> MonthlyAnswerCounts? {
        guard let dayBefore = period.startDate.addingDays(-1) else { return nil }
        let previousPeriod = try AccountingCalendarEngine.period(containing: dayBefore, accountingDay: accountingDay)
        guard let snapshot = try completedSnapshot(for: previousPeriod, in: context) else { return nil }
        let rows = try AccountHistoryStore.snapshotEntries(snapshotID: snapshot.id, in: context)
        let counts = counts(answers: rows.map(\.answerRawValue))
        return counts.eligible > 0 ? counts : nil
    }

    /// Only an explicit, readable answer counts (rule 1 above). It is pure, so it is not tied to the
    /// main actor and the tests can call it directly.
    nonisolated static func counts(answers: [String?]) -> MonthlyAnswerCounts {
        let answered = answers.filter { raw in
            guard let raw else { return false }
            return AccountAnswer(rawValue: raw) != nil
        }.count
        return MonthlyAnswerCounts(answered: answered, eligible: answers.count)
    }

    /// The period's completed snapshot, if one exists. The predicate names one stored value and the
    /// end date is matched here, so the query stays a simple one.
    private static func completedSnapshot(
        for period: AccountingPeriod,
        in context: ModelContext
    ) throws -> CompletedAccountSnapshotRecord? {
        let startISO = period.startDate.iso8601
        let endISO = period.endDate.iso8601
        let matches = try context.fetch(FetchDescriptor<CompletedAccountSnapshotRecord>(
            predicate: #Predicate { $0.periodStartDateISO == startISO }
        ))
        return matches
            .filter { $0.periodEndDateISO == endISO }
            .max { $0.versionNumber < $1.versionNumber }
    }

    /// The period's working account, if one exists.
    private static func workingAccount(
        for period: AccountingPeriod,
        in context: ModelContext
    ) throws -> WorkingAccountRecord? {
        let startISO = period.startDate.iso8601
        let endISO = period.endDate.iso8601
        let matches = try context.fetch(FetchDescriptor<WorkingAccountRecord>(
            predicate: #Predicate { $0.periodStartDateISO == startISO }
        ))
        return matches
            .filter { $0.periodEndDateISO == endISO }
            .max { $0.versionNumber < $1.versionNumber }
    }
}
