import Foundation

extension CivilDate {
    /// This date moved by a whole number of days. Pure proleptic-Gregorian arithmetic in a
    /// fixed UTC calendar, so no device time zone or DST rule can change the result.
    func addingDays(_ days: Int) -> CivilDate? {
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(identifier: "UTC") else { return nil }
        calendar.timeZone = utc
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              let moved = calendar.date(byAdding: .day, value: days, to: start) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: moved)
        guard let newYear = parts.year, let newMonth = parts.month, let newDay = parts.day else { return nil }
        return try? CivilDate(year: newYear, month: newMonth, day: newDay)
    }
}

/// One upcoming occurrence of a recurring commitment.
struct UpcomingOccurrence: Equatable, Sendable, Identifiable {
    let date: CivilDate
    /// True when the user removed this one occurrence from the schedule.
    let isSkipped: Bool

    var id: String { date.iso8601 }
}

/// Upcoming occurrences of a recurring commitment, with skipped ones marked.
///
/// A skipped occurrence is stored as a one-day pause interval that starts on the
/// occurrence date. It only removes that date from the schedule: the commitment, its
/// amounts and every account stay as they were.
@MainActor
enum RecurringOccurrences {
    /// Long enough to cover the next several occurrences of any frequency, yearly included.
    static let searchWindowDays = 800

    static func isSkip(_ pause: PauseIntervalValue) -> Bool {
        guard let end = pause.endDate else { return false }
        return pause.startDate.addingDays(1) == end
    }

    /// The first `count` occurrences on or after `from`, in date order. Empty for a
    /// once-off or an incomplete record. Occurrences after an effective end date never appear.
    static func upcoming(
        for commitment: CommitmentRecord,
        pauses: [PauseIntervalValue],
        from: CivilDate,
        count: Int
    ) throws -> [UpcomingOccurrence] {
        guard count > 0,
              commitment.kindRawValue == CommitmentKind.recurring.rawValue,
              let last = from.addingDays(searchWindowDays),
              let schedule = CommitmentManagement.scheduleValue(for: commitment, pauses: pauses),
              let unskipped = CommitmentManagement.scheduleValue(
                  for: commitment,
                  pauses: pauses.filter { !isSkip($0) }
              ) else {
            return []
        }
        let window = try AccountingPeriod(startDate: from, endDate: last)
        let scheduled = Set(
            try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: schedule, in: window)
                .map(\.iso8601)
        )
        let dates = try CommitmentEligibilityEngine.eligibleOccurrenceDates(for: unskipped, in: window)
            .sorted()
        return dates.prefix(count).map { date in
            UpcomingOccurrence(date: date, isSkipped: !scheduled.contains(date.iso8601))
        }
    }
}
