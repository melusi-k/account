import Foundation
import Testing
@testable import Account

struct ForecastEngineTests {
    private func date(_ iso: String) throws -> CivilDate {
        try CivilDate(iso8601: iso)
    }

    private func recurring(
        _ name: String,
        anchor: String,
        frequency: RecurrenceFrequency,
        amount: DecimalAmount? = nil,
        end: String? = nil,
        pauses: [PauseIntervalValue] = []
    ) throws -> ForecastCommitment {
        let anchorDate = try date(anchor)
        let endDate: CivilDate? = try end.map { try date($0) }
        return ForecastCommitment(
            id: UUID(),
            name: name,
            categoryLabel: "Household",
            schedule: CommitmentSchedule(
                kind: .recurring(
                    anchorDate: anchorDate,
                    frequency: frequency,
                    interval: 1,
                    activationDate: anchorDate
                ),
                effectiveEndDate: endDate,
                pauses: pauses
            ),
            amount: amount
        )
    }

    private func onceOff(_ name: String, due: String, amount: DecimalAmount? = nil) throws -> ForecastCommitment {
        ForecastCommitment(
            id: UUID(),
            name: name,
            categoryLabel: "Family",
            schedule: CommitmentSchedule(kind: .onceOff(dueDate: try date(due))),
            amount: amount
        )
    }

    @Test func horizonIsThreePeriods() throws {
        let result = try ForecastEngine.forecast(
            commitments: [],
            today: date("2027-01-10"),
            accountingDay: 1
        )
        #expect(result.count == 3)
        let expected1 = try date("2027-01-01")
        #expect(result[0].period.startDate == expected1)
        let expected2 = try date("2027-02-01")
        #expect(result[1].period.startDate == expected2)
        let expected3 = try date("2027-03-01")
        #expect(result[2].period.startDate == expected3)
        #expect(result.allSatisfy { $0.items.isEmpty && $0.totals.isEmpty })
    }

    @Test func aPeriodCountBelowOneGivesNothing() throws {
        let result = try ForecastEngine.forecast(
            commitments: [],
            today: date("2027-01-10"),
            accountingDay: 1,
            periodCount: 0
        )
        #expect(result.isEmpty)
    }

    @Test func onlyOccurrencesFromTodayOnAreShown() throws {
        let weekly = try recurring("Gardener", anchor: "2027-01-01", frequency: .weekly)
        let result = try ForecastEngine.forecast(
            commitments: [weekly],
            today: date("2027-01-10"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].items.map(\.date.iso8601) == ["2027-01-15", "2027-01-22", "2027-01-29"])
    }

    @Test func todayItselfIsIncluded() throws {
        let weekly = try recurring("Gardener", anchor: "2027-01-01", frequency: .weekly)
        let result = try ForecastEngine.forecast(
            commitments: [weekly],
            today: date("2027-01-15"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].items.first?.date.iso8601 == "2027-01-15")
    }

    @Test func fortnightlyFollowsItsAnchor() throws {
        let fortnightly = try recurring("Cleaner", anchor: "2027-01-01", frequency: .fortnightly)
        let result = try ForecastEngine.forecast(
            commitments: [fortnightly],
            today: date("2027-01-01"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].items.map(\.date.iso8601) == ["2027-01-01", "2027-01-15", "2027-01-29"])
    }

    @Test func aMonthlyDayThatDoesNotExistFallsOnTheMonthEnd() throws {
        let monthly = try recurring("Levy", anchor: "2027-01-31", frequency: .monthly)
        let result = try ForecastEngine.forecast(
            commitments: [monthly],
            today: date("2027-01-31"),
            accountingDay: 1
        )
        let dates = result.flatMap(\.items).map(\.date.iso8601)
        #expect(dates == ["2027-01-31", "2027-02-28", "2027-03-31"])
    }

    @Test func aLeapYearFebruaryKeepsItsExtraDay() throws {
        let monthly = try recurring("Levy", anchor: "2028-01-31", frequency: .monthly)
        let result = try ForecastEngine.forecast(
            commitments: [monthly],
            today: date("2028-02-01"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].items.map(\.date.iso8601) == ["2028-02-29"])
    }

    @Test func aPausedStretchIsLeftOut() throws {
        let pause = try PauseIntervalValue(startDate: date("2027-01-10"), endDate: date("2027-01-24"))
        let weekly = try recurring("Gardener", anchor: "2027-01-01", frequency: .weekly, pauses: [pause])
        let result = try ForecastEngine.forecast(
            commitments: [weekly],
            today: date("2027-01-01"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].items.map(\.date.iso8601) == ["2027-01-01", "2027-01-08", "2027-01-29"])
    }

    @Test func occurrencesAfterTheEndDateAreLeftOut() throws {
        let weekly = try recurring("Gardener", anchor: "2027-01-01", frequency: .weekly, end: "2027-01-16")
        let result = try ForecastEngine.forecast(
            commitments: [weekly],
            today: date("2027-01-01"),
            accountingDay: 1
        )
        #expect(result.flatMap(\.items).map(\.date.iso8601) == ["2027-01-01", "2027-01-08", "2027-01-15"])
    }

    @Test func aOnceOffAppearsOnlyInItsPeriodAndOnlyIfNotPast() throws {
        let future = try onceOff("Car service", due: "2027-02-14")
        let past = try onceOff("Old bill", due: "2027-01-05")
        let beyond = try onceOff("Far away", due: "2027-06-01")
        let result = try ForecastEngine.forecast(
            commitments: [future, past, beyond],
            today: date("2027-01-10"),
            accountingDay: 1
        )
        #expect(result[0].items.isEmpty)
        #expect(result[1].items.map(\.commitmentName) == ["Car service"])
        #expect(result[2].items.isEmpty)
    }

    @Test func itemsAreSortedByDateThenName() throws {
        let beta = try onceOff("beta", due: "2027-01-20")
        let alpha = try onceOff("Alpha", due: "2027-01-20")
        let early = try onceOff("Zed", due: "2027-01-12")
        let result = try ForecastEngine.forecast(
            commitments: [beta, alpha, early],
            today: date("2027-01-10"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].items.map(\.commitmentName) == ["Zed", "Alpha", "beta"])
    }

    @Test func totalsAreSummedPerCurrencyAndNeverConverted() throws {
        let rand = try DecimalAmount(value: "100.50", currencyCode: "ZAR")
        let moreRand = try DecimalAmount(value: "200", currencyCode: "ZAR")
        let dollars = try DecimalAmount(value: "10", currencyCode: "USD")
        let items = [
            try onceOff("Rent", due: "2027-01-20", amount: rand),
            try onceOff("School", due: "2027-01-21", amount: moreRand),
            try onceOff("Subscription", due: "2027-01-22", amount: dollars)
        ]
        let result = try ForecastEngine.forecast(
            commitments: items,
            today: date("2027-01-10"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].totals.map(\.currencyCode) == ["USD", "ZAR"])
        #expect(result[0].totals[0].amount == Decimal(10))
        #expect(result[0].totals[1].amount == Decimal(string: "300.5"))
    }

    @Test func aCommitmentWithoutAnAmountShowsAsADateOnly() throws {
        let noAmount = try onceOff("Car service", due: "2027-01-20")
        let result = try ForecastEngine.forecast(
            commitments: [noAmount],
            today: date("2027-01-10"),
            accountingDay: 1,
            periodCount: 1
        )
        #expect(result[0].items.count == 1)
        #expect(result[0].items[0].amount == nil)
        #expect(result[0].totals.isEmpty)
    }

    @Test func theAccountingDayShapesThePeriods() throws {
        let result = try ForecastEngine.forecast(
            commitments: [],
            today: date("2027-01-10"),
            accountingDay: 25
        )
        let expected4 = try date("2026-12-25")
        #expect(result[0].period.startDate == expected4)
        let expected5 = try date("2027-01-24")
        #expect(result[0].period.endDate == expected5)
        let expected6 = try date("2027-01-25")
        #expect(result[1].period.startDate == expected6)
    }

    @Test func aRecurringCommitmentRepeatsInEachPeriod() throws {
        let monthly = try recurring("Rent", anchor: "2027-01-01", frequency: .monthly)
        let result = try ForecastEngine.forecast(
            commitments: [monthly],
            today: date("2027-01-10"),
            accountingDay: 1
        )
        #expect(result.map { $0.items.count } == [0, 1, 1])
    }
}
