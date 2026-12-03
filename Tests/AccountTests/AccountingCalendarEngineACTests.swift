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

    @Test("AC-018 accounting days 29, 30 and 31 remain continuous across common and leap February")
    func monthEndAccountingDaysRemainContinuous() throws {
        for day in [29, 30, 31] {
            let dayText = String(format: "%02d", day)
            let previousMarchDayText = String(format: "%02d", day - 1)
            let previousBoundaryDayText = String(format: "%02d", day - 1)
            let previousAprilBoundaryDayText = String(format: "%02d", min(day, 30) - 1)

            let commonJanuary = try AccountingCalendarEngine.period(
                containing: try date("2027-01-31"), accountingDay: day
            )
            #expect(commonJanuary.startDate.iso8601 == "2027-01-\(dayText)")
            #expect(commonJanuary.endDate.iso8601 == "2027-02-27")

            let commonFebruary = try AccountingCalendarEngine.nextPeriod(
                after: commonJanuary, accountingDay: day
            )
            #expect(commonFebruary.startDate.iso8601 == "2027-02-28")
            #expect(commonFebruary.endDate.iso8601 == "2027-03-\(previousBoundaryDayText)")

            let commonMarch = try AccountingCalendarEngine.nextPeriod(
                after: commonFebruary, accountingDay: day
            )
            #expect(commonMarch.startDate.iso8601 == "2027-03-\(dayText)")
            #expect(commonMarch.endDate.iso8601 == "2027-04-\(previousAprilBoundaryDayText)")

            let leapJanuary = try AccountingCalendarEngine.period(
                containing: try date("2028-01-31"), accountingDay: day
            )
            #expect(leapJanuary.startDate.iso8601 == "2028-01-\(dayText)")
            #expect(leapJanuary.endDate.iso8601 == "2028-02-28")

            let leapFebruary = try AccountingCalendarEngine.nextPeriod(
                after: leapJanuary, accountingDay: day
            )
            #expect(leapFebruary.startDate.iso8601 == "2028-02-29")
            #expect(leapFebruary.endDate.iso8601 == "2028-03-\(previousBoundaryDayText)")

            let leapMarch = try AccountingCalendarEngine.nextPeriod(
                after: leapFebruary, accountingDay: day
            )
            #expect(leapMarch.startDate.iso8601 == "2028-03-\(dayText)")
            #expect(leapMarch.endDate.iso8601 == "2028-04-\(previousAprilBoundaryDayText)")
        }
    }

    @Test("AC-019 changing accounting day preserves the open period and creates one continuous bridge")
    func accountingDayChangeCreatesContinuousBridge() throws {
        let openPeriod = try period("2027-01-25", "2027-02-24")

        let bridge = try AccountingCalendarEngine.nextPeriod(after: openPeriod, accountingDay: 10)
        #expect(openPeriod.startDate.iso8601 == "2027-01-25")
        #expect(openPeriod.endDate.iso8601 == "2027-02-24")
        #expect(bridge.startDate.iso8601 == "2027-02-25")
        #expect(bridge.endDate.iso8601 == "2027-03-09")

        let firstRegularPeriod = try AccountingCalendarEngine.nextPeriod(after: bridge, accountingDay: 10)
        #expect(firstRegularPeriod.startDate.iso8601 == "2027-03-10")
        #expect(firstRegularPeriod.endDate.iso8601 == "2027-04-09")
    }

    // MARK: Range limits throw instead of trapping

    @Test("AC-017 the full January to April inspection sequence is exact for accounting days 1 and 25")
    func januaryToAprilInspectionSequenceIsExact() throws {
        let expectations: [(inside: String, accountingDay: Int, start: String, end: String)] = [
            ("2027-01-10", 1, "2027-01-01", "2027-01-31"),
            ("2027-02-10", 1, "2027-02-01", "2027-02-28"),
            ("2027-03-10", 1, "2027-03-01", "2027-03-31"),
            ("2027-04-10", 1, "2027-04-01", "2027-04-30"),
            ("2027-01-10", 25, "2026-12-25", "2027-01-24"),
            ("2027-02-10", 25, "2027-01-25", "2027-02-24"),
            ("2027-03-10", 25, "2027-02-25", "2027-03-24"),
            ("2027-04-10", 25, "2027-03-25", "2027-04-24")
        ]
        // The exact boundaries already chain with no gap and no overlap: each period's
        // start is the day after the previous period's end in both rows above.
        for expectation in expectations {
            let period = try AccountingCalendarEngine.period(
                containing: try date(expectation.inside),
                accountingDay: expectation.accountingDay
            )
            #expect(period.startDate.iso8601 == expectation.start)
            #expect(period.endDate.iso8601 == expectation.end)
        }
    }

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
        // The equal-sort tie-break (Decision 104: name A-Z ignoring case, then oldest-added)
        // is asserted in CommitmentOrderingTests.
    }

    // MARK: AC-015 end while paused

    @Test("AC-015 ending while an open pause is active excludes occurrences after the end date")
    func endWhileOpenPausedExcludesLaterOccurrences() throws {
        // Paused from 12 January with no resume, then ended effective 20 January.
        // The open pause is closed at the effective end date, so 12 and 19 January are
        // skipped and nothing after the end date can become eligible.
        let accountPeriod = try period("2027-01-01", "2027-02-28")
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date("2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try date("2027-01-01")
            ),
            effectiveEndDate: try date("2027-01-20"),
            pauses: [try PauseIntervalValue(startDate: try date("2027-01-12"))]
        )
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: accountPeriod
        )
        #expect(dates.map(\.iso8601) == ["2027-01-05"])
    }

    @Test("AC-015 an occurrence after a closed pause and before the end date stays eligible")
    func occurrenceAfterClosedPauseBeforeEndStaysEligible() throws {
        // Pause 12-19 January (exclusive resume), then end effective 20 January.
        // 19 January falls after the pause and before the end, so it remains eligible;
        // 26 January is after the end date and is excluded.
        let accountPeriod = try period("2027-01-01", "2027-01-31")
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date("2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try date("2027-01-01")
            ),
            effectiveEndDate: try date("2027-01-20"),
            pauses: [try PauseIntervalValue(
                startDate: try date("2027-01-12"),
                endDate: try date("2027-01-19")
            )]
        )
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: accountPeriod
        )
        #expect(dates.map(\.iso8601) == ["2027-01-05", "2027-01-19"])
    }

    @Test("AC-015 end while paused creates no duplicate or post-end occurrences in later periods")
    func endWhilePausedProducesNothingInLaterPeriods() throws {
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date("2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try date("2027-01-01")
            ),
            effectiveEndDate: try date("2027-01-20"),
            pauses: [try PauseIntervalValue(startDate: try date("2027-01-12"))]
        )
        let february = try period("2027-02-01", "2027-02-28")
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: february).isEmpty)
    }

    // MARK: AC-013, AC-014 and AC-016 — batched recurrence boundary coverage

    @Test("AC-013 monthly anchors clamp independently; yearly leap-day anchor restores in leap years")
    func monthEndAndLeapDayAnchorsDoNotDrift() throws {
        let expected: [(String, RecurrenceFrequency, String, [String])] = [
            ("2027-01-29", .monthly, "2027-04-30", ["2027-01-29", "2027-02-28", "2027-03-29", "2027-04-29"]),
            ("2027-01-30", .monthly, "2027-04-30", ["2027-01-30", "2027-02-28", "2027-03-30", "2027-04-30"]),
            ("2027-01-31", .monthly, "2027-05-31", ["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30", "2027-05-31"]),
            ("2028-02-29", .yearly, "2032-12-31", ["2028-02-29", "2029-02-28", "2030-02-28", "2031-02-28", "2032-02-29"])
        ]

        for (anchor, frequency, endDate, expectedDates) in expected {
            let actual = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
                for: recurring(anchor: anchor, frequency: frequency),
                in: try period("2027-01-01", endDate)
            )
            #expect(actual.map(\.iso8601) == expectedDates)
        }
    }

    @Test("AC-014 pause start is inclusive and resume date is active again")
    func pauseBoundariesAreInclusiveThenExclusive() throws {
        let schedule = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date("2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try date("2027-01-01")
            ),
            pauses: [try PauseIntervalValue(
                startDate: date("2027-01-12"),
                endDate: date("2027-01-26")
            )]
        )
        let actual = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: try period("2027-01-01", "2027-02-28")
        )
        #expect(actual.map(\.iso8601) == ["2027-01-05", "2027-01-26", "2027-02-02", "2027-02-09", "2027-02-16", "2027-02-23"])
    }

    @Test("AC-016 a prior eligible occurrence survives pause and end changes within the period")
    func earlierOccurrencesSurvivePauseAndEndChanges() throws {
        let accountPeriod = try period("2027-01-01", "2027-01-31")
        let paused = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date("2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try date("2027-01-01")
            ),
            pauses: [try PauseIntervalValue(
                startDate: date("2027-01-12"),
                endDate: date("2027-01-26")
            )]
        )
        let ended = CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date("2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: try date("2027-01-01")
            ),
            effectiveEndDate: try date("2027-01-20")
        )

        let pausedDates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: paused, in: accountPeriod)
        let endedDates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: ended, in: accountPeriod)
        #expect(pausedDates.map(\.iso8601) == ["2027-01-05", "2027-01-26"])
        #expect(endedDates.map(\.iso8601) == ["2027-01-05", "2027-01-12", "2027-01-19"])
    }


    @Test("AC-007 activation date gates an earlier recurrence anchor without shifting its cadence")
    func activationDateGatesAnchoredOccurrences() throws {
        let schedule = try recurring(
            anchor: "2027-01-05",
            frequency: .weekly,
            activation: "2027-01-12"
        )
        let actual = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: try period("2027-01-01", "2027-01-31")
        )
        #expect(actual.map(\.iso8601) == ["2027-01-12", "2027-01-19", "2027-01-26"])
    }

    @MainActor
    @Test("AC-015 overlapping pauses normalize once and eligibility resumes on the exclusive end date")
    func overlappingPausesSkipOccurrencesOnceAndResumeOnBoundary() throws {
        let first = try PauseIntervalValue(
            startDate: date("2027-01-12"),
            endDate: date("2027-01-26")
        )
        let second = try PauseIntervalValue(
            startDate: date("2027-01-19"),
            endDate: date("2027-02-02")
        )
        let normalized = PauseIntervalNormalizer.normalize([first, second])
        #expect(normalized.count == 1)
        #expect(normalized[0].startDate.iso8601 == "2027-01-12")
        #expect(normalized[0].endDate?.iso8601 == "2027-02-02")

        let schedule = try CommitmentSchedule(
            kind: .recurring(
                anchorDate: date("2027-01-05"),
                frequency: .weekly,
                interval: 1,
                activationDate: date("2027-01-01")
            ),
            pauses: normalized
        )
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
            for: schedule,
            in: period("2027-01-01", "2027-02-28")
        )
        #expect(dates.map(\.iso8601) == [
            "2027-01-05",
            "2027-02-02",
            "2027-02-09",
            "2027-02-16",
            "2027-02-23"
        ])
    }


    @MainActor
    @Test("AC-050 non-first accounting day keeps month-end-adjusted periods continuous and non-overlapping")
    func monthEndAdjustedPeriodsRemainContinuous() throws {
        let januaryToFebruary = try AccountingCalendarEngine.period(
            containing: date("2027-02-27"),
            accountingDay: 31
        )
        #expect(januaryToFebruary.startDate.iso8601 == "2027-01-31")
        #expect(januaryToFebruary.endDate.iso8601 == "2027-02-27")
        #expect(MonthlyAccountEngine.periodLabel(januaryToFebruary) == "31 Jan – 27 Feb")

        let februaryToMarch = try AccountingCalendarEngine.nextPeriod(
            after: januaryToFebruary,
            accountingDay: 31
        )
        #expect(februaryToMarch.startDate.iso8601 == "2027-02-28")
        #expect(februaryToMarch.endDate.iso8601 == "2027-03-30")
        #expect(try date("2027-02-28") == februaryToMarch.startDate)

        let marchToApril = try AccountingCalendarEngine.nextPeriod(
            after: februaryToMarch,
            accountingDay: 31
        )
        #expect(marchToApril.startDate.iso8601 == "2027-03-31")
        #expect(marchToApril.endDate.iso8601 == "2027-04-29")

        #expect(januaryToFebruary.endDate < februaryToMarch.startDate)
        #expect(februaryToMarch.endDate < marchToApril.startDate)
        #expect(januaryToFebruary.endDate.iso8601 == "2027-02-27")
        #expect(februaryToMarch.startDate.iso8601 == "2027-02-28")
        #expect(februaryToMarch.endDate.iso8601 == "2027-03-30")
        #expect(marchToApril.startDate.iso8601 == "2027-03-31")
    }
}
