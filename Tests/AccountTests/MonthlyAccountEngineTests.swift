import Foundation
import Testing
@testable import Account

struct MonthlyAccountEngineTests {
    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func january2027(accountingDay: Int = 1) throws -> AccountingPeriod {
        try AccountingCalendarEngine.period(containing: date("2027-01-15"), accountingDay: accountingDay)
    }

    private func weekly(
        anchor: String,
        activation: String? = nil,
        end: String? = nil,
        pauses: [PauseIntervalValue] = []
    ) throws -> CommitmentSchedule {
        try CommitmentSchedule(
            kind: .recurring(
                anchorDate: date(anchor),
                frequency: .weekly,
                interval: 1,
                activationDate: date(activation ?? anchor)
            ),
            effectiveEndDate: end.map { try? date($0) } ?? nil,
            pauses: pauses
        )
    }

    private func entry(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(timeIntervalSince1970: 1_000),
        dueDate: CivilDate? = nil,
        kind: CommitmentKind = .recurring,
        isEnded: Bool = false,
        answer: AccountAnswer? = nil
    ) -> WalkthroughEntry {
        WalkthroughEntry(
            id: id,
            commitmentID: UUID(),
            name: name,
            categoryID: UUID(),
            categoryName: "Household",
            kind: kind,
            createdAt: createdAt,
            dueDate: dueDate,
            eligibleOccurrenceDates: [],
            amountCanonical: nil,
            currencyCode: nil,
            isEnded: isEnded,
            answer: answer,
            note: nil,
            lastSavedAt: nil
        )
    }

    // MARK: Eligibility (AC-021a, Decision 80)

    @Test("AC-021a: a mid-period pause excludes its occurrences but keeps 5 and 26 January")
    func pauseExcludesOccurrences() throws {
        let pause = try PauseIntervalValue(startDate: date("2027-01-12"), endDate: date("2027-01-26"))
        let schedule = try weekly(anchor: "2027-01-05", pauses: [pause])
        let period = try january2027()
        let eligible = try MonthlyAccountEngine.eligibleOccurrences(
            schedulesByCommitment: [UUID(): schedule],
            in: period
        )
        #expect(eligible.values.first == [try date("2027-01-05"), try date("2027-01-26")])
    }

    @Test("AC-021a: ending on 20 January keeps 5, 12 and 19 January and excludes 26 January")
    func endRetainsEarlierOccurrences() throws {
        let schedule = try weekly(anchor: "2027-01-05", end: "2027-01-20")
        let period = try january2027()
        let eligible = try MonthlyAccountEngine.eligibleOccurrences(
            schedulesByCommitment: [UUID(): schedule],
            in: period
        )
        #expect(eligible.values.first == [
            try date("2027-01-05"), try date("2027-01-12"), try date("2027-01-19")
        ])
    }

    @Test("AC-021a/Decision 80: a once-off is eligible in the period of its due date, not its creation date")
    func onceOffDueDateDeterminesPeriod() throws {
        let january = try january2027()
        let february = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)

        let januaryDue = try CommitmentSchedule(kind: .onceOff(dueDate: date("2027-01-20")))
        let inJanuary = try MonthlyAccountEngine.eligibleOccurrences(
            schedulesByCommitment: [UUID(): januaryDue],
            in: january
        )
        #expect(inJanuary.count == 1)

        // The same commitment after its due date moved to 5 February (AC-021a case 4).
        let februaryDue = try CommitmentSchedule(kind: .onceOff(dueDate: date("2027-02-05")))
        let notInJanuary = try MonthlyAccountEngine.eligibleOccurrences(
            schedulesByCommitment: [UUID(): februaryDue],
            in: january
        )
        let inFebruary = try MonthlyAccountEngine.eligibleOccurrences(
            schedulesByCommitment: [UUID(): februaryDue],
            in: february
        )
        #expect(notInJanuary.isEmpty)
        #expect(inFebruary.count == 1)
    }

    // MARK: Presentation order (AC-021b, Decisions 86 and 104)

    @Test("AC-021b: the walkthrough sorts by the selected preference with the Decision 104 tie-break")
    func orderingFollowsPreferenceWithTieBreak() throws {
        let due = try date("2027-01-20")
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 2_000)
        let entries = [
            entry(name: "gamma", createdAt: older, dueDate: due),
            entry(name: "Alpha", createdAt: newer, dueDate: due),
            entry(name: "alpha", createdAt: older, dueDate: due)
        ]

        let ordered = MonthlyAccountEngine.orderedEntries(entries, sort: .dueDate)
        // Equal due dates: name A-Z ignoring case, then oldest-added first.
        #expect(ordered.map(\.name) == ["alpha", "Alpha", "gamma"])

        let alphabetical = MonthlyAccountEngine.orderedEntries(entries, sort: .alphabetical)
        #expect(alphabetical.map(\.name) == ["alpha", "Alpha", "gamma"])

        let recent = MonthlyAccountEngine.orderedEntries(entries, sort: .recentlyAdded)
        #expect(recent.first?.name == "Alpha")
    }

    // MARK: Resume position and completion gate (AC-022, AC-024)

    @Test("Resume lands on the first unanswered entry, or past the end when all are answered")
    func resumeIndexFindsFirstUnanswered() {
        let entries = [
            entry(name: "A", answer: .kept),
            entry(name: "B", answer: nil),
            entry(name: "C", answer: .notKept)
        ]
        #expect(MonthlyAccountEngine.resumeIndex(of: entries) == 1)
        #expect(MonthlyAccountEngine.resumeIndex(of: []) == 0)
        let allAnswered = [entry(name: "A", answer: .kept), entry(name: "B", answer: .partlyKept)]
        #expect(MonthlyAccountEngine.resumeIndex(of: allAnswered) == 2)
    }

    @Test("The completion gate requires at least one entry and an answer on every entry")
    func completionGate() {
        #expect(!MonthlyAccountEngine.canComplete([]))
        #expect(!MonthlyAccountEngine.canComplete([
            entry(name: "A", answer: .kept),
            entry(name: "B", answer: nil)
        ]))
        #expect(MonthlyAccountEngine.canComplete([
            entry(name: "A", answer: .kept),
            entry(name: "B", answer: .partlyKept)
        ]))
    }

    // MARK: Once-off carry-forward prompt (Decision 6, AC-023)

    @Test("A partly-kept once-off that is still active needs the carry-forward-or-close decision")
    func onceOffDecisionDetection() {
        let partlyKeptActive = entry(name: "A", kind: .onceOff, isEnded: false, answer: .partlyKept)
        let partlyKeptEnded = entry(name: "B", kind: .onceOff, isEnded: true, answer: .partlyKept)
        let keptActive = entry(name: "C", kind: .onceOff, isEnded: false, answer: .kept)
        let recurringPartlyKept = entry(name: "D", kind: .recurring, isEnded: false, answer: .partlyKept)
        #expect(MonthlyAccountEngine.requiresOnceOffDecision(partlyKeptActive))
        #expect(!MonthlyAccountEngine.requiresOnceOffDecision(partlyKeptEnded))
        #expect(!MonthlyAccountEngine.requiresOnceOffDecision(keptActive))
        #expect(!MonthlyAccountEngine.requiresOnceOffDecision(recurringPartlyKept))
    }

    // MARK: Period label (AC-050)

    @Test("AC-050: labels show the inclusive start and end dates")
    func periodLabelFormat() throws {
        let period = try AccountingPeriod(startDate: date("2027-01-31"), endDate: date("2027-02-27"))
        #expect(MonthlyAccountEngine.periodLabel(period) == "31 Jan – 27 Feb")
    }

    // MARK: Accountable periods (Decision 16, AC-020, AC-024)

    @Test("Missed periods with eligible commitments are listed; empty periods never are")
    func accountablePeriodsSkipEmptyAndStopAtEarliest() throws {
        let onceOff = try CommitmentSchedule(kind: .onceOff(dueDate: date("2027-02-10")))
        let weeklyFromJanuary = try weekly(anchor: "2027-01-05")
        let schedules: [UUID: CommitmentSchedule] = [UUID(): onceOff, UUID(): weeklyFromJanuary]

        let periods = try MonthlyAccountEngine.accountablePeriods(
            schedulesByCommitment: schedules,
            accountingDay: 1,
            through: date("2027-03-10")
        )
        #expect(periods.map(\.startDate) == [
            try date("2027-03-01"), try date("2027-02-01"), try date("2027-01-01")
        ])
    }

    @Test("No commitments means no accountable periods at all")
    func accountablePeriodsEmptyWithoutCommitments() throws {
        let periods = try MonthlyAccountEngine.accountablePeriods(
            schedulesByCommitment: [:],
            accountingDay: 1,
            through: date("2027-03-10")
        )
        #expect(periods.isEmpty)
    }
}
