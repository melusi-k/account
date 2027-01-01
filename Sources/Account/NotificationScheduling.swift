import Foundation
import SwiftData
import UserNotifications

/// The notification operations the reminder flow needs (BL-06), behind a protocol so
/// permission and scheduling stay unit-testable without the system notification
/// center. Reminder notifications are identified per kind so they can be rebuilt.
/// Sendable so @MainActor code (ReminderSync, the views) can call its nonisolated
/// async methods without a sending-across-actors error.
protocol NotificationScheduling: Sendable {
    func authorizationState() async -> NotificationPermissionState
    func requestAuthorization() async -> NotificationPermissionState
    func scheduleMonthEndReminder(on date: CivilDate, at time: LocalTimeOfDay) async throws
    func scheduleMidMonthNudge(on date: CivilDate, at time: LocalTimeOfDay) async throws
    func removePendingReminders() async
    /// #158: one reminder on the morning an occurrence is due, identified per occurrence so the
    /// pending set can be rebuilt without leaving a stale one behind.
    func scheduleDueReminder(_ candidate: DueReminderCandidate, at time: LocalTimeOfDay) async throws
    func removeDueReminders() async
    /// #159: one notification a week, carrying where a tap on it should land.
    func scheduleWeeklyDigest(_ message: WeeklyDigestMessage, on date: CivilDate, at time: LocalTimeOfDay) async throws
    func removeWeeklyDigest() async
}

enum ReminderNotificationKind {
    static let monthEndIdentifier = "account.reminder.month-end"
    static let midMonthIdentifier = "account.reminder.mid-month"
    /// Every due-morning reminder shares this prefix, so they are found and rebuilt as a set.
    static let duePrefix = "account.reminder.due."
    /// #159: the weekly digest. One at a time, so it needs no prefix.
    static let weeklyDigestIdentifier = "account.reminder.weekly"
    /// #159: where a tap on the digest lands, read back when the notification is opened.
    static let destinationKey = "account.notification.destination"
}

/// The live scheduler: a thin wrapper over UNUserNotificationCenter. It holds no
/// product rules; every decision comes from ReminderScheduleEngine. A calendar
/// trigger fires at the picked wall-clock time in the device's current time zone.
/// UNUserNotificationCenter is safe to call from any thread, hence @unchecked.
struct LiveNotificationScheduler: NotificationScheduling, @unchecked Sendable {
    private let center = UNUserNotificationCenter.current()
    /// Read when a reminder is built rather than captured at launch, so a change in Settings takes
    /// effect at the next rebuild of the pending set (#383).
    private let hidesNames: @Sendable () -> Bool

    init(hidesNames: @escaping @Sendable () -> Bool = { PrivacyPreferences.hidesNames(in: .standard) }) {
        self.hidesNames = hidesNames
    }

    func authorizationState() async -> NotificationPermissionState {
        let settings = await center.notificationSettings()
        return Self.map(settings.authorizationStatus)
    }

    func requestAuthorization() async -> NotificationPermissionState {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        return granted ? .granted : .denied
    }

    func scheduleMonthEndReminder(on date: CivilDate, at time: LocalTimeOfDay) async throws {
        let content = UNMutableNotificationContent()
        content.title = "Time for your monthly account"
        content.body = "A few honest minutes, then the month is faced."
        content.sound = .default
        try await schedule(
            identifier: ReminderNotificationKind.monthEndIdentifier,
            content: content,
            on: date,
            at: time
        )
    }

    func scheduleMidMonthNudge(on date: CivilDate, at time: LocalTimeOfDay) async throws {
        let content = UNMutableNotificationContent()
        content.title = "Anything new to record?"
        content.body = "A quick note now makes the monthly account easier."
        content.sound = .default
        try await schedule(
            identifier: ReminderNotificationKind.midMonthIdentifier,
            content: content,
            on: date,
            at: time
        )
    }

    func removePendingReminders() async {
        center.removePendingNotificationRequests(withIdentifiers: [
            ReminderNotificationKind.monthEndIdentifier,
            ReminderNotificationKind.midMonthIdentifier
        ])
    }

    func scheduleDueReminder(_ candidate: DueReminderCandidate, at time: LocalTimeOfDay) async throws {
        let content = UNMutableNotificationContent()
        let text = DueReminderCopy.text(for: candidate, hidesNames: hidesNames())
        content.title = text.title
        content.body = text.body
        content.sound = .default
        content.categoryIdentifier = DueReminderCategory.categoryIdentifier(
            for: candidate,
            appLockEnabled: UserDefaults.standard.bool(forKey: AppLockPreferences.enabledKey)
        )
        content.userInfo = [
            DueReminderCategory.commitmentKey: candidate.commitmentID.uuidString,
            DueReminderCategory.dateKey: (candidate.occurrenceDate ?? candidate.date).iso8601
        ]
        try await schedule(
            identifier: candidate.notificationIdentifier,
            content: content,
            on: candidate.date,
            at: time
        )
    }

    func scheduleWeeklyDigest(_ message: WeeklyDigestMessage, on date: CivilDate, at time: LocalTimeOfDay) async throws {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        content.userInfo = [ReminderNotificationKind.destinationKey: message.destination.rawValue]
        try await schedule(
            identifier: ReminderNotificationKind.weeklyDigestIdentifier,
            content: content,
            on: date,
            at: time
        )
    }

    func removeWeeklyDigest() async {
        center.removePendingNotificationRequests(withIdentifiers: [
            ReminderNotificationKind.weeklyDigestIdentifier
        ])
    }

    func removeDueReminders() async {
        let pending = await center.pendingNotificationRequests()
        let identifiers = pending
            .map(\.identifier)
            .filter { $0.hasPrefix(ReminderNotificationKind.duePrefix) }
        guard !identifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    private func schedule(
        identifier: String,
        content: UNNotificationContent,
        on date: CivilDate,
        at time: LocalTimeOfDay
    ) async throws {
        var components = DateComponents()
        components.year = date.year
        components.month = date.month
        components.day = date.day
        components.hour = time.hour
        components.minute = time.minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try await center.add(request)
    }

    static func map(_ status: UNAuthorizationStatus) -> NotificationPermissionState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .authorized, .provisional, .ephemeral:
            return .granted
        case .denied:
            return .denied
        @unknown default:
            return .denied
        }
    }
}

/// Applies scheduling decisions to the notification scheduler (BL-06): pending
/// account reminders are rebuilt from the current decisions, so a stale reminder
/// can never survive a preference, permission or eligibility change. Main-actor
/// isolated so non-Sendable schedulers never cross actors.
@MainActor
enum ReminderSync {
    static func synchronize(
        monthEnd: ReminderScheduleDecision,
        midMonth: ReminderScheduleDecision,
        time: LocalTimeOfDay?,
        scheduler: NotificationScheduling
    ) async throws {
        await scheduler.removePendingReminders()
        if case .scheduled(let date) = monthEnd, let time {
            try await scheduler.scheduleMonthEndReminder(on: date, at: time)
        }
        if case .scheduled(let date) = midMonth, let time {
            try await scheduler.scheduleMidMonthNudge(on: date, at: time)
        }
    }

    /// #158: rebuilds the due-morning reminders as a set. Every pending due reminder is removed
    /// first, so a paid, skipped, paused or ended occurrence cannot leave one behind.
    static func synchronizeDue(
        _ decision: DueReminderDecision,
        time: LocalTimeOfDay?,
        scheduler: NotificationScheduling
    ) async throws {
        await scheduler.removeDueReminders()
        guard case .schedule(let candidates) = decision, let time else { return }
        for candidate in candidates {
            try await scheduler.scheduleDueReminder(candidate, at: time)
        }
    }

    /// #159: the weekly digest is one notification, rebuilt from the current decision so a week that
    /// now has nothing to say cannot leave last week's message pending.
    static func synchronizeWeekly(
        _ decision: WeeklyDigestDecision,
        time: LocalTimeOfDay?,
        scheduler: NotificationScheduling
    ) async throws {
        await scheduler.removeWeeklyDigest()
        guard case .schedule(let message, let date) = decision, let time else { return }
        try await scheduler.scheduleWeeklyDigest(message, on: date, at: time)
    }
}

/// Recomputes reminder decisions from live state and applies them (BL-06). Sync is
/// best-effort: a failure never blocks the app, which stays fully usable without
/// notifications (Decision 26).
@MainActor
enum ReminderCoordinator {
    static func synchronizeReminders(
        in context: ModelContext,
        scheduler: NotificationScheduling,
        defaults: UserDefaults = .standard,
        today: CivilDate = CivilDate.today()
    ) async {
        let preferences = ReminderPreferences.load(defaults: defaults)
        let permission = await scheduler.authorizationState()
        let accountingDay = defaults.object(forKey: FirstLaunchSetup.accountingDayKey) == nil
            ? 1
            : defaults.integer(forKey: FirstLaunchSetup.accountingDayKey)
        do {
            let period = try AccountingCalendarEngine.period(
                containing: today,
                accountingDay: accountingDay
            )
            let eligible = try MonthlyAccountStore.eligibleSet(in: period, in: context)
            let monthEnd = ReminderScheduleEngine.monthEndDecision(
                period: period,
                eligibleCommitmentCount: eligible.count,
                preferences: preferences,
                permission: permission
            )
            let midMonth = ReminderScheduleEngine.midMonthNudgeDecision(
                period: period,
                eligibleCommitmentCount: eligible.count,
                preferences: preferences,
                permission: permission
            )
            try await ReminderSync.synchronize(
                monthEnd: monthEnd,
                midMonth: midMonth,
                time: preferences.monthEndTime,
                scheduler: scheduler
            )
            let candidates = (try? DueReminderCandidates.gather(
                in: context,
                from: today,
                accountingDay: accountingDay
            )) ?? []
            let due = DueReminderEngine.decision(
                candidates: DueReminderSnoozes.apply(
                    to: candidates, today: today, accountingDay: accountingDay, defaults: defaults, in: context
                ),
                preferences: preferences,
                permission: permission
            )
            try await ReminderSync.synchronizeDue(
                due,
                time: preferences.dueMorningTime,
                scheduler: scheduler
            )
            let figures = (try? WeeklyDigestReader.gather(
                in: context,
                from: today,
                accountingDay: accountingDay
            )) ?? .nothing
            let weekly = WeeklyDigestEngine.decision(
                figures: figures,
                preferences: preferences,
                permission: permission,
                today: today
            )
            try await ReminderSync.synchronizeWeekly(
                weekly,
                time: preferences.weeklyDigestTime,
                scheduler: scheduler
            )
        } catch {
            // Best-effort: the app never depends on a scheduled notification.
        }
    }
}

/// Chooses the scheduler the app uses. Release builds always get the live
/// UNUserNotificationCenter wrapper. Debug builds (which the CI UI tests use) can be
/// launched with `-uiTestNotificationPermission <notDetermined|denied|granted|grantOnRequest>`
/// to get a fixed-answer scheduler, so permission states that iOS controls can be
/// asserted without the system prompt. The hook is compiled out of Release.
enum ReminderEnvironment {
    static func makeScheduler() -> any NotificationScheduling {
        #if DEBUG
        if let mode = UserDefaults.standard.string(forKey: "uiTestNotificationPermission"),
           let stub = UITestNotificationScheduler(mode: mode) {
            return stub
        }
        #endif
        return LiveNotificationScheduler()
    }
}

#if DEBUG
/// Fixed-answer scheduler for UI tests: reports a set permission state, optionally
/// granting it when the explicit "Turn on reminders" request is made, and schedules
/// nothing.
struct UITestNotificationScheduler: NotificationScheduling {
    let state: NotificationPermissionState
    let grantsOnRequest: Bool

    init?(mode: String) {
        switch mode {
        case "notDetermined":
            state = .notDetermined
            grantsOnRequest = false
        case "denied":
            state = .denied
            grantsOnRequest = false
        case "granted":
            state = .granted
            grantsOnRequest = false
        case "grantOnRequest":
            state = .notDetermined
            grantsOnRequest = true
        default:
            return nil
        }
    }

    func authorizationState() async -> NotificationPermissionState { state }

    func requestAuthorization() async -> NotificationPermissionState {
        grantsOnRequest ? .granted : state
    }

    func scheduleMonthEndReminder(on date: CivilDate, at time: LocalTimeOfDay) async throws {}
    func scheduleMidMonthNudge(on date: CivilDate, at time: LocalTimeOfDay) async throws {}
    func removePendingReminders() async {}
    func scheduleDueReminder(_ candidate: DueReminderCandidate, at time: LocalTimeOfDay) async throws {}
    func removeDueReminders() async {}
    func scheduleWeeklyDigest(_ message: WeeklyDigestMessage, on date: CivilDate, at time: LocalTimeOfDay) async throws {}
    func removeWeeklyDigest() async {}
}
#endif
