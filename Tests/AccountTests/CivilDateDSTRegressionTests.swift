import Foundation
import Testing
@testable import Account

/// Regression tests for Decisions 102 and 103: due dates and period boundaries are civil
/// dates with no time of day, so clock changes and time zones cannot move them.
/// The engine takes no Date or TimeZone, so these assert exact civil-date results on days
/// when real zones change their clocks.
struct CivilDateDSTRegressionTests {
    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    private func weekly(anchor: String) throws -> CommitmentSchedule {
        CommitmentSchedule(
            kind: .recurring(
                anchorDate: try date(anchor),
                frequency: .weekly,
                interval: 1,
                activationDate: try date("2020-01-01")
            )
        )
    }

    @Test("AC-012 AC-017 periods and weekly dates stay exact on 2027 clock-change days")
    func clockChangeDaysDoNotMoveDates() throws {
        // US spring forward 2027-03-14, US fall back 2027-11-07, EU spring forward 2027-03-28,
        // EU fall back 2027-10-31, Sydney spring forward 2027-10-03, Sydney fall back 2027-04-04.
        let cases: [(anchor: String, start: String, end: String, expected: [String])] = [
            ("2027-03-07", "2027-03-01", "2027-03-31", ["2027-03-07", "2027-03-14", "2027-03-21", "2027-03-28"]),
            ("2027-10-31", "2027-10-01", "2027-11-30",
             ["2027-10-31", "2027-11-07", "2027-11-14", "2027-11-21", "2027-11-28"]),
            ("2027-04-04", "2027-04-01", "2027-04-30", ["2027-04-04", "2027-04-11", "2027-04-18", "2027-04-25"]),
            ("2027-10-03", "2027-10-01", "2027-10-31", ["2027-10-03", "2027-10-10", "2027-10-17", "2027-10-24", "2027-10-31"])
        ]
        for testCase in cases {
            let period = try AccountingPeriod(
                startDate: try date(testCase.start),
                endDate: try date(testCase.end)
            )
            let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(
                for: try weekly(anchor: testCase.anchor),
                in: period
            )
            #expect(dates.map(\.iso8601) == testCase.expected)
        }
    }

    @Test("AC-017 accounting periods that contain a clock-change day keep their calendar boundaries")
    func periodsContainingClockChangesKeepBoundaries() throws {
        let usSpring = try AccountingCalendarEngine.period(containing: try date("2027-03-14"), accountingDay: 1)
        let euFall = try AccountingCalendarEngine.period(containing: try date("2027-10-31"), accountingDay: 25)
        let usFall = try AccountingCalendarEngine.period(containing: try date("2027-11-07"), accountingDay: 31)

        #expect(usSpring.startDate.iso8601 == "2027-03-01")
        #expect(usSpring.endDate.iso8601 == "2027-03-31")
        #expect(euFall.startDate.iso8601 == "2027-10-25")
        #expect(euFall.endDate.iso8601 == "2027-11-24")
        #expect(usFall.startDate.iso8601 == "2027-10-31")
        #expect(usFall.endDate.iso8601 == "2027-11-29")
    }

    @Test("AC-012 once-off due dates stay on their calendar date on a clock-change day")
    func onceOffDueDateOnClockChangeDay() throws {
        let period = try AccountingPeriod(
            startDate: try date("2027-03-01"),
            endDate: try date("2027-03-31")
        )
        let onSpringForward = CommitmentSchedule(kind: .onceOff(dueDate: try date("2027-03-14")))
        let dayAfter = CommitmentSchedule(kind: .onceOff(dueDate: try date("2027-04-01")))
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: onSpringForward, in: period)
            .map(\.iso8601) == ["2027-03-14"])
        #expect(try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: dayAfter, in: period).isEmpty)
    }

    @Test("AC-012 Decision 103 the same instant reads as the local civil date of each device zone")
    func sameInstantReadsAsLocalCivilDatePerZone() throws {
        // 2027-03-14 22:30 UTC is already 15 March in Johannesburg (always UTC+2) and
        // still 14 March in New York (UTC-4 once US daylight saving begins on 2027-03-14).
        let instant = try #require(ISO8601DateFormatter().date(from: "2027-03-14T22:30:00Z"))
        var johannesburg = Calendar(identifier: .gregorian)
        johannesburg.timeZone = try #require(TimeZone(identifier: "Africa/Johannesburg"))
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))

        #expect(CivilDate(localDate: instant, calendar: johannesburg).iso8601 == "2027-03-15")
        #expect(CivilDate(localDate: instant, calendar: newYork).iso8601 == "2027-03-14")
    }

    @Test("AC-017 Decision 103 a stored due date keeps its calendar date when the device zone changes")
    func storedDueDateKeepsCalendarDateAcrossZones() throws {
        // The stored value is a civil date, not an instant: no device zone can shift it,
        // and the period containing it comes from pure day arithmetic with no zone at all.
        let dueDate = try date("2027-03-14")
        #expect(try CivilDate(iso8601: dueDate.iso8601) == dueDate)
        let period = try AccountingCalendarEngine.period(containing: dueDate, accountingDay: 1)
        #expect(period.startDate.iso8601 == "2027-03-01")
        #expect(period.endDate.iso8601 == "2027-03-31")

        // Only "today" follows the device zone (Decision 103); a period read for the same
        // instant is identical whichever zone the device is in, because the engine never
        // sees a time zone.
        let instant = try #require(ISO8601DateFormatter().date(from: "2027-03-14T22:30:00Z"))
        var johannesburg = Calendar(identifier: .gregorian)
        johannesburg.timeZone = try #require(TimeZone(identifier: "Africa/Johannesburg"))
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let todayJohannesburg = CivilDate(localDate: instant, calendar: johannesburg)
        let todayNewYork = CivilDate(localDate: instant, calendar: newYork)
        let periodJohannesburg = try AccountingCalendarEngine.period(containing: todayJohannesburg, accountingDay: 1)
        let periodNewYork = try AccountingCalendarEngine.period(containing: todayNewYork, accountingDay: 1)
        #expect(periodJohannesburg.startDate.iso8601 == "2027-03-01")
        #expect(periodJohannesburg.endDate.iso8601 == "2027-03-31")
        #expect(periodNewYork.startDate.iso8601 == "2027-03-01")
        #expect(periodNewYork.endDate.iso8601 == "2027-03-31")
    }

    @Test("AC-012 civil dates carry no time zone, so encoding and decoding preserve the same date")
    func civilDateRoundTripCarriesNoTimeZone() throws {
        let original = try date("2027-03-14")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(CivilDate.self, from: data)
        #expect(decoded == original)
        #expect(decoded.iso8601 == "2027-03-14")
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("T"))
        #expect(!json.contains("Z"))
    }
}
