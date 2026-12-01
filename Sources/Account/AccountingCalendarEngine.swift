import Foundation

enum AccountingCalendarError: Error, Equatable {
    case invalidAccountingDay
    case invalidPeriodRange
    case invalidRecurrenceInterval
}

/// A closed, inclusive civil-date range. Consecutive periods share no dates and have no gaps.
struct AccountingPeriod: Equatable, Sendable {
    let startDate: CivilDate
    let endDate: CivilDate

    init(startDate: CivilDate, endDate: CivilDate) throws {
        guard startDate <= endDate else {
            throw AccountingCalendarError.invalidPeriodRange
        }
        self.startDate = startDate
        self.endDate = endDate
    }
}

enum AccountingCalendarEngine {
    /// Returns the accounting period containing date for the selected monthly anchor day.
    /// Date arithmetic is Gregorian and date-only; no local-time or DST policy is implied.
    static func period(
        containing date: CivilDate,
        accountingDay: Int
    ) throws -> AccountingPeriod {
        guard (1...31).contains(accountingDay) else {
            throw AccountingCalendarError.invalidAccountingDay
        }

        let thisMonth = boundary(year: date.year, month: date.month, day: accountingDay)
        let start = date < thisMonth
            ? boundary(year: date.year, month: date.month, day: accountingDay, monthOffset: -1)
            : thisMonth
        let nextStart = boundary(year: start.year, month: start.month, day: accountingDay, monthOffset: 1)
        return try AccountingPeriod(startDate: start, endDate: addDays(nextStart, -1))
    }

    /// Returns the next continuous period after currentPeriod when the accounting-day
    /// preference changes. The first period bridges from the existing boundary to the
    /// first new-anchor date on or after it; later periods use the new anchor normally.
    static func nextPeriod(
        after currentPeriod: AccountingPeriod,
        accountingDay: Int
    ) throws -> AccountingPeriod {
        guard (1...31).contains(accountingDay) else {
            throw AccountingCalendarError.invalidAccountingDay
        }
        let nextStart = addDays(currentPeriod.endDate, 1)
        let candidate = boundary(
            year: nextStart.year,
            month: nextStart.month,
            day: accountingDay
        )
        let newAnchor = candidate < nextStart
            ? boundary(year: nextStart.year, month: nextStart.month, day: accountingDay, monthOffset: 1)
            : candidate
        // If the new anchor lands exactly on the next start, this is already a
        // regular period and must run through the day before the following anchor.
        // Otherwise this is the one-off bridge period ending immediately before it.
        let endBoundary = newAnchor == nextStart
            ? boundary(year: newAnchor.year, month: newAnchor.month, day: accountingDay, monthOffset: 1)
            : newAnchor
        let end = addDays(endBoundary, -1)
        return try AccountingPeriod(startDate: nextStart, endDate: end)
    }

    private static func boundary(
        year: Int,
        month: Int,
        day: Int,
        monthOffset: Int = 0
    ) -> CivilDate {
        let monthIndex = year * 12 + (month - 1) + monthOffset
        let targetYear = monthIndex / 12
        let targetMonth = monthIndex % 12 + 1
        let clampedDay = min(day, daysInMonth(year: targetYear, month: targetMonth))
        // Inputs are constrained by CivilDate and month offsets are small.
        return try! CivilDate(year: targetYear, month: targetMonth, day: clampedDay)
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2:
            return isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    private static func isLeapYear(_ year: Int) -> Bool {
        year.isMultiple(of: 400) || (year.isMultiple(of: 4) && !year.isMultiple(of: 100))
    }

    fileprivate static func addDays(_ value: CivilDate, _ days: Int) -> CivilDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: value.year, month: value.month, day: value.day)
        let date = calendar.date(from: components)!
        let shifted = calendar.date(byAdding: .day, value: days, to: date)!
        let result = calendar.dateComponents([.year, .month, .day], from: shifted)
        return try! CivilDate(year: result.year!, month: result.month!, day: result.day!)
    }
}

struct CommitmentSchedule: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case onceOff(dueDate: CivilDate)
        case recurring(
            anchorDate: CivilDate,
            frequency: RecurrenceFrequency,
            interval: Int,
            activationDate: CivilDate
        )
    }

    let kind: Kind
    let effectiveEndDate: CivilDate?
    let pauses: [PauseIntervalValue]

    init(
        kind: Kind,
        effectiveEndDate: CivilDate? = nil,
        pauses: [PauseIntervalValue] = []
    ) {
        self.kind = kind
        self.effectiveEndDate = effectiveEndDate
        self.pauses = PauseIntervalNormalizer.normalize(pauses)
    }
}

enum CommitmentEligibilityEngine {
    /// Returns the exact scheduled occurrence dates eligible in this inclusive period.
    /// A recurring commitment is eligible once when at least one occurrence survives
    /// activation, effective-end and half-open pause interval filtering.
    static func eligibleOccurrenceDates(
        for schedule: CommitmentSchedule,
        in period: AccountingPeriod
    ) throws -> [CivilDate] {
        switch schedule.kind {
        case let .onceOff(dueDate):
            guard period.startDate <= dueDate,
                  dueDate <= period.endDate,
                  schedule.effectiveEndDate.map({ dueDate <= $0 }) ?? true else {
                return []
            }
            return [dueDate]

        case let .recurring(anchorDate, frequency, interval, activationDate):
            guard interval > 0 else {
                throw AccountingCalendarError.invalidRecurrenceInterval
            }
            let candidates = try RecurrenceOccurrenceGenerator.occurrences(
                anchorDate: anchorDate,
                frequency: frequency,
                interval: interval,
                from: period.startDate,
                through: period.endDate
            )
            return candidates.filter { occurrence in
                occurrence >= activationDate
                    && (schedule.effectiveEndDate.map { occurrence <= $0 } ?? true)
                    && !schedule.pauses.contains { pause in
                        occurrence >= pause.startDate
                            && (pause.endDate.map { occurrence < $0 } ?? true)
                    }
            }
        }
    }
}

private enum RecurrenceOccurrenceGenerator {
    static func occurrences(
        anchorDate: CivilDate,
        frequency: RecurrenceFrequency,
        interval: Int,
        from start: CivilDate,
        through end: CivilDate
    ) throws -> [CivilDate] {
        guard interval > 0 else {
            throw AccountingCalendarError.invalidRecurrenceInterval
        }

        var result: [CivilDate] = []
        var index = 0
        while true {
            let occurrence = occurrence(
                anchor: anchorDate,
                frequency: frequency,
                interval: interval,
                index: index
            )
            if occurrence > end { break }
            if occurrence >= start { result.append(occurrence) }
            index += 1
        }
        return result
    }

    private static func occurrence(
        anchor: CivilDate,
        frequency: RecurrenceFrequency,
        interval: Int,
        index: Int
    ) -> CivilDate {
        switch frequency {
        case .weekly, .fortnightly:
            let weeksPerOccurrence = frequency == .weekly ? 1 : 2
            return AccountingCalendarEngine.addDays(anchor, index * interval * weeksPerOccurrence * 7)
        case .monthly:
            let monthOffset = index * interval
            let monthIndex = anchor.year * 12 + (anchor.month - 1) + monthOffset
            let year = monthIndex / 12
            let month = monthIndex % 12 + 1
            let day = min(anchor.day, daysInMonth(year: year, month: month))
            return try! CivilDate(year: year, month: month, day: day)
        case .yearly:
            let year = anchor.year + index * interval
            let day = min(anchor.day, daysInMonth(year: year, month: anchor.month))
            return try! CivilDate(year: year, month: anchor.month, day: day)
        }
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2:
            return year.isMultiple(of: 400) || (year.isMultiple(of: 4) && !year.isMultiple(of: 100)) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}
