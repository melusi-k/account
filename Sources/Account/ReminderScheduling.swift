import Foundation

enum ReminderSchedulingError: Error, Equatable {
    case invalidTimeOfDay
}

/// A wall-clock time of day for local reminders (BL-06, Decision 24). Compared and
/// stored without any time-zone or DST policy: it is the local time the user picked.
struct LocalTimeOfDay: Equatable, Codable, Sendable {
    let hour: Int
    let minute: Int

    init(hour: Int, minute: Int) throws {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw ReminderSchedulingError.invalidTimeOfDay
        }
        self.hour = hour
        self.minute = minute
    }

    /// Canonical "HH:mm" storage form.
    var canonical: String {
        String(format: "%02d:%02d", hour, minute)
    }

    init?(canonical: String) {
        let parts = canonical.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              let value = try? LocalTimeOfDay(hour: hour, minute: minute) else {
            return nil
        }
        self = value
    }
}

/// In-app reminder preferences (BL-06, Decisions 24–26, 90). The month-end reminder
/// defaults to on, with the time chosen by the user rather than a universal default;
/// the optional mid-month nudge defaults to off. A denied or unavailable iOS
/// permission never changes these stored values.
struct ReminderPreferences: Equatable, Sendable {
    static let monthEndEnabledKey = "monthEndReminderEnabled"
    static let monthEndTimeKey = "monthEndReminderTime"
    static let midMonthNudgeEnabledKey = "midMonthNudgeEnabled"
    /// #158: the reminder on the morning an occurrence is due. Off until the person turns it on,
    /// with its own time, because it is a new reminder and not the month-end one moved.
    static let dueMorningEnabledKey = "dueMorningReminderEnabled"
    static let dueMorningTimeKey = "dueMorningReminderTime"
    /// #159: the weekly digest. Off until the person turns it on, with its own weekday and time,
    /// because it is a new reminder and not the month-end one moved.
    static let weeklyDigestEnabledKey = "weeklyDigestEnabled"
    static let weeklyDigestTimeKey = "weeklyDigestTime"
    /// Monday 1 ... Sunday 7, the same numbering `WeeklyDigestEngine.weekday(of:)` returns.
    static let weeklyDigestWeekdayKey = "weeklyDigestWeekday"

    var monthEndEnabled: Bool
    var monthEndTime: LocalTimeOfDay?
    var midMonthNudgeEnabled: Bool
    var dueMorningEnabled: Bool = false
    var dueMorningTime: LocalTimeOfDay? = nil
    var weeklyDigestEnabled: Bool = false
    var weeklyDigestTime: LocalTimeOfDay? = nil
    /// Defaults to Monday, so turning the digest on without choosing a day still schedules one.
    var weeklyDigestWeekday: Int = 1

    static func load(defaults: UserDefaults = .standard) -> ReminderPreferences {
        let enabled = defaults.object(forKey: monthEndEnabledKey) == nil
            ? true
            : defaults.bool(forKey: monthEndEnabledKey)
        let time = defaults.string(forKey: monthEndTimeKey).flatMap { LocalTimeOfDay(canonical: $0) }
        let nudge = defaults.bool(forKey: midMonthNudgeEnabledKey)
        let dueEnabled = defaults.bool(forKey: dueMorningEnabledKey)
        let dueTime = defaults.string(forKey: dueMorningTimeKey).flatMap { LocalTimeOfDay(canonical: $0) }
        let digestEnabled = defaults.bool(forKey: weeklyDigestEnabledKey)
        let digestTime = defaults.string(forKey: weeklyDigestTimeKey).flatMap { LocalTimeOfDay(canonical: $0) }
        let digestWeekday = defaults.object(forKey: weeklyDigestWeekdayKey) == nil
            ? 1
            : defaults.integer(forKey: weeklyDigestWeekdayKey)
        return ReminderPreferences(
            monthEndEnabled: enabled,
            monthEndTime: time,
            midMonthNudgeEnabled: nudge,
            dueMorningEnabled: dueEnabled,
            dueMorningTime: dueTime,
            weeklyDigestEnabled: digestEnabled,
            weeklyDigestTime: digestTime,
            weeklyDigestWeekday: digestWeekday
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(monthEndEnabled, forKey: Self.monthEndEnabledKey)
        defaults.set(monthEndTime?.canonical, forKey: Self.monthEndTimeKey)
        defaults.set(midMonthNudgeEnabled, forKey: Self.midMonthNudgeEnabledKey)
        defaults.set(dueMorningEnabled, forKey: Self.dueMorningEnabledKey)
        defaults.set(dueMorningTime?.canonical, forKey: Self.dueMorningTimeKey)
        defaults.set(weeklyDigestEnabled, forKey: Self.weeklyDigestEnabledKey)
        defaults.set(weeklyDigestTime?.canonical, forKey: Self.weeklyDigestTimeKey)
        defaults.set(weeklyDigestWeekday, forKey: Self.weeklyDigestWeekdayKey)
    }
}

/// The app's view of iOS notification permission (BL-06, Decisions 25–26). The
/// system prompt is only ever requested after the explicit in-app confirmation;
/// that wiring lives with the UI, this state is what the scheduler sees.
enum NotificationPermissionState: Equatable, Sendable {
    case notDetermined
    case granted
    case denied
}

enum ReminderSkipReason: Equatable, Sendable {
    case preferenceOff
    case noReminderTimeChosen
    case permissionUnavailable
    case emptyPeriod
}

/// What the scheduler should do for one accounting period (BL-06, Decisions 88–90).
enum ReminderScheduleDecision: Equatable, Sendable {
    /// Schedule the reminder on this date at the preference time.
    case scheduled(CivilDate)
    /// Nothing to schedule; the reason is recorded for honest presentation.
    case skipped(ReminderSkipReason)
}

/// Deterministic reminder scheduling rules (BL-06). The month-end reminder lands on
/// the last day of the account month and only for a period with eligible
/// commitments; an empty period never gets a reminder. The optional mid-month
/// nudge follows the same permission and eligibility rules at the period midpoint.
enum ReminderScheduleEngine {
    static func monthEndDecision(
        period: AccountingPeriod,
        eligibleCommitmentCount: Int,
        preferences: ReminderPreferences,
        permission: NotificationPermissionState
    ) -> ReminderScheduleDecision {
        guard preferences.monthEndEnabled else { return .skipped(.preferenceOff) }
        guard preferences.monthEndTime != nil else { return .skipped(.noReminderTimeChosen) }
        guard permission == .granted else { return .skipped(.permissionUnavailable) }
        guard eligibleCommitmentCount > 0 else { return .skipped(.emptyPeriod) }
        return .scheduled(period.endDate)
    }

    static func midMonthNudgeDecision(
        period: AccountingPeriod,
        eligibleCommitmentCount: Int,
        preferences: ReminderPreferences,
        permission: NotificationPermissionState
    ) -> ReminderScheduleDecision {
        guard preferences.midMonthNudgeEnabled else { return .skipped(.preferenceOff) }
        guard preferences.monthEndTime != nil else { return .skipped(.noReminderTimeChosen) }
        guard permission == .granted else { return .skipped(.permissionUnavailable) }
        guard eligibleCommitmentCount > 0 else { return .skipped(.emptyPeriod) }
        return .scheduled(midPeriodDate(of: period))
    }

    /// The date halfway through the period, rounding toward the start.
    static func midPeriodDate(of period: AccountingPeriod) -> CivilDate {
        let start = dayNumber(of: period.startDate)
        let end = dayNumber(of: period.endDate)
        let mid = start + (end - start) / 2
        // A midpoint of two valid dates always reconstructs; the start date is the
        // safe fallback rather than a crash.
        return civilDate(fromDayNumber: mid) ?? period.startDate
    }

    // Rata Die day numbering keeps midpoint arithmetic calendar-deterministic.
    static func dayNumber(of date: CivilDate) -> Int {
        let year = date.year
        var dayOfYear = date.day
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let daysBeforeMonth = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
        dayOfYear += daysBeforeMonth[date.month - 1]
        if leap && date.month > 2 {
            dayOfYear += 1
        }
        let y = year - 1
        return 365 * y + y / 4 - y / 100 + y / 400 + dayOfYear
    }

    static func civilDate(fromDayNumber dayNumber: Int) -> CivilDate? {
        let year = yearContaining(dayNumber: dayNumber)
        guard let yearStart = try? CivilDate(year: year, month: 1, day: 1) else {
            return nil
        }
        var dayOfYear = dayNumber - self.dayNumber(of: yearStart) + 1
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        var monthLengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        if leap {
            monthLengths[1] = 29
        }
        var month = 1
        for length in monthLengths {
            if dayOfYear <= length {
                break
            }
            dayOfYear -= length
            month += 1
        }
        return try? CivilDate(year: year, month: month, day: dayOfYear)
    }

    private static func yearContaining(dayNumber: Int) -> Int {
        var low = 1
        var high = 9999
        while low < high {
            let mid = (low + high + 1) / 2
            if let start = try? CivilDate(year: mid, month: 1, day: 1),
               self.dayNumber(of: start) <= dayNumber {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }
}
