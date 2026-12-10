import Foundation
import Testing
@testable import Account

/// FIN-07's scope line reads "filter and search by period, category and transaction type". The
/// register reads history through `TransactionManagement.transactions(in: period:)`; these tests cover
/// the navigation that reaches a period other than today's, at the calendar level where the stepping
/// happens.
struct PeriodNavigationTests {
    private func date(_ iso8601: String) throws -> CivilDate {
        try CivilDate(iso8601: iso8601)
    }

    @Test func thePreviousPeriodEndsTheDayBeforeTheCurrentOneStarts() throws {
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
        let december = try AccountingCalendarEngine.previousPeriod(before: january, accountingDay: 1)

        #expect(december.startDate.iso8601 == "2025-12-01")
        #expect(december.endDate.iso8601 == "2025-12-31")
        #expect(december.endDate < january.startDate)
    }

    @Test func steppingBackAndForwardReturnsToTheSamePeriod() throws {
        let february = try AccountingCalendarEngine.period(containing: try date("2026-02-10"), accountingDay: 1)
        let january = try AccountingCalendarEngine.previousPeriod(before: february, accountingDay: 1)
        let back = try AccountingCalendarEngine.nextPeriod(after: january, accountingDay: 1)

        #expect(back == february)
    }

    @Test func aNonDefaultAccountingDayStepsBackToItsOwnBoundary() throws {
        // With the anchor on the 25th, 24 January belongs to the period that started 25 December.
        let current = try AccountingCalendarEngine.period(containing: try date("2026-01-24"), accountingDay: 25)
        #expect(current.startDate.iso8601 == "2025-12-25")
        #expect(current.endDate.iso8601 == "2026-01-24")

        let previous = try AccountingCalendarEngine.previousPeriod(before: current, accountingDay: 25)
        #expect(previous.startDate.iso8601 == "2025-11-25")
        #expect(previous.endDate.iso8601 == "2025-12-24")
    }

    @Test func aNonsenseAccountingDayIsRefusedWhenStepping() throws {
        let january = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
        #expect(throws: AccountingCalendarError.invalidAccountingDay) {
            try AccountingCalendarEngine.previousPeriod(before: january, accountingDay: 0)
        }
    }

    @Test func steppingBackThroughAYearReachesLastJanuary() throws {
        var period = try AccountingCalendarEngine.period(containing: try date("2026-01-15"), accountingDay: 1)
        for _ in 0..<12 {
            period = try AccountingCalendarEngine.previousPeriod(before: period, accountingDay: 1)
        }
        #expect(period.startDate.iso8601 == "2025-01-01")
        #expect(period.endDate.iso8601 == "2025-01-31")
    }
}
