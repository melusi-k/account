import Foundation
import Testing
@testable import Account

/// Accounting calendar engine tests that map directly to acceptance-criteria ids.
/// They add to, and do not replace, the engine tests in AccountAppTests.
struct AccountingCalendarEngineACTests {
    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func period(_ start: String, _ end: String) throws -> AccountingPeriod {
        try AccountingPeriod(startDate: try date(start), endDate: try date(end))
    }

    private func recurring(
        anchor: String,
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        activation: String = "2020-01-01"
    ) throws -> CommitmentSchedule {
        CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date(anchor),
                frequency: frequency,
                interval: interval,
                activationDate: try date(activation)
            )
        )
    }

    // MARK: Date arithmetic without Calendar, TimeZone or DST

    @Test("AC-012 weekly recurrence crosses month and year ends exactly")
    func weeklyRecurrenceCrossesYearEnd() throws {
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: try recurring(anchor: "2026-12-28", frequency: .weekly),
            in: try period("2026-12-01", "2027-01-31")
        )
        #expect(dates.map(\.iso8601) == [
            "2026-12-28", "2027-01-04", "2027-01-11", "2027-01-18", "2027-01-25"
        ])
    }

    @Test("AC-012 fortnightly recurrence honours the 29 February leap day")
    func fortnightlyRecurrenceCrossesLeapDay() throws {
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: try recurring(anchor: "2028-02-15", frequency: .fortnightly),
            in: try period("2028-02-01", "2028-03-31")
        )
        #expect(dates.map(\.iso8601) == ["2028-02-15", "2028-02-29", "2028-03-14", "2028-03-28"])
    }

    @Test("AC-012 weekly interval of two steps fourteen days")
    func weeklyIntervalTwoStepsFourteenDays() throws {
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: try recurring(anchor: "2027-01-05", frequency: .weekly, interval: 2),
            in: try period("2027-01-01", "2027-02-28")
        )
        #expect(dates.map(\.iso8601) == ["2027-01-05", "2027-01-19", "2027-02-02", "2027-02-16"])
    }

    @Test("AC-017 period boundaries are exact across common and leap February")
    func periodBoundariesAcrossFebruary() throws {
        let common = try AccountingCalendarEngine.period(containing: try date("2027-03-01"), accountingDay: 1)
        let leap = try AccountingCalendarEngine.period(containing: try date("2028-02-29"), accountingDay: 1)
        let yearEnd = try AccountingCalendarEngine.period(containing: try date("2026-12-31"), accountingDay: 1)

        #expect(common.startDate.iso8601 == "2027-03-01")
        #expect(common.endDate.iso8601 == "2027-03-31")
        #expect(leap.startDate.iso8601 == "2028-02-01")
        #expect(leap.endDate.iso8601 == "2028-02-29")
        #expect(yearEnd.startDate.iso8601 == "2026-12-01")
        #expect(yearEnd.endDate.iso8601 == "2026-12-31")

        let nextAfterYearEnd = try AccountingCalendarEngine.nextPeriod(after: yearEnd, accountingDay: 1)
        #expect(nextAfterYearEnd.startDate.iso8601 == "2027-01-01")
        #expect(nextAfterYearEnd.endDate.iso8601 == "2027-01-31")
    }

    // MARK: Range limits throw instead of trapping

    @Test("Dates outside years 1 to 9999 throw instead of trapping")
    func outOfRangeDatesThrow() throws {
        #expect(throws: DomainValueError.invalidCivilDate) {
            try AccountingCalendarEngine.period(containing: try CivilDate(iso8601: "0001-01-15"), accountingDay: 31)
        }
        #expect(throws: DomainValueError.invalidCivilDate) {
            try AccountingCalendarEngine.nextPeriod(
                after: try AccountingPeriod(
                    startDate: try CivilDate(iso8601: "9999-12-01"),
                    endDate: try CivilDate(iso8601: "9999-12-31")
                ),
                accountingDay: 1
            )
        }
    }

    @Test("Yearly recurrence stops at the supported year range without trapping")
    func yearlyRecurrenceStopsAtYearRange() throws {
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: try recurring(anchor: "9998-06-15", frequency: .yearly),
            in: try period("9998-01-01", "9999-12-31")
        )
        #expect(dates.map(\.iso8601) == ["9998-06-15", "9999-06-15"])
    }

    // MARK: Determinism

    @Test("AC-012 AC-013 AC-017 repeated runs return identical periods and eligibility")
    func repeatedRunsAreIdentical() throws {
        func snapshot() throws -> [String] {
            var lines: [String] = []
            for accountingDay in [1, 15, 25, 29, 30, 31] {
                var current = try AccountingCalendarEngine.period(
                    containing: try date("2027-01-31"),
                    accountingDay: accountingDay
                )
                for _ in 0..<26 {
                    lines.append("\(accountingDay) \(current.startDate.iso8601) \(current.endDate.iso8601)")
                    current = try AccountingCalendarEngine.nextPeriod(after: current, accountingDay: accountingDay)
                }
            }
            let wide = try period("2027-01-01", "2029-12-31")
            for frequency in [RecurrenceFrequency.weekly, .fortnightly, .monthly, .yearly] {
                for anchor in ["2024-02-29", "2027-01-31", "2027-01-05"] {
                    let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
                        for: try recurring(anchor: anchor, frequency: frequency),
                        in: wide
                    )
                    lines.append("\(frequency) \(anchor) " + dates.map(\.iso8601).joined(separator: ","))
                }
            }
            return lines
        }

        let first = try snapshot()
        #expect(!first.isEmpty)
        for _ in 0..<50 {
            #expect(try snapshot() == first)
        }
    }

    // MARK: AC-021b, the part that exists in the engine today

    @Test("AC-021b eligibility does not depend on the order commitments are presented in")
    func eligibilityIsIndependentOfPresentationOrder() throws {
        let accountPeriod = try period("2027-01-01", "2027-01-31")
        let schedules: [CommitmentSchedule] = [
            try recurring(anchor: "2027-01-05", frequency: .weekly),
            try recurring(anchor: "2027-01-31", frequency: .monthly),
            CommitmentSchedule(kind: .onceOff(dueDate: try date("2027-01-20"))),
            CommitmentSchedule(kind: .onceOff(dueDate: try date("2027-02-01"))),
            try recurring(anchor: "2027-01-05", frequency: .fortnightly)
        ]

        func eligibleDates(presentedAs order: [Int]) throws -> [Int: [String]] {
            var result: [Int: [String]] = [:]
            for position in order {
                result[position] = try CommitmentEligibilityEngine
                    .eligibleOccurrenceDates(for: schedules[position], in: accountPeriod)
                    .map(\.iso8601)
            }
            return result
        }

        let natural = try eligibleDates(presentedAs: Array(schedules.indices))
        #expect(try eligibleDates(presentedAs: Array(schedules.indices.reversed())) == natural)
        #expect(try eligibleDates(presentedAs: [3, 1, 4, 0, 2]) == natural)
        #expect(natural[2] == ["2027-01-20"])
        #expect(natural[3] == [])
        // Equal-sort tie-break order is undecided (AC-021b), so no tie order is asserted here.
    }
}
