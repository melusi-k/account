import Foundation
import UserNotifications

// #159: where a tap on a reminder lands. The destination is decided when the notification is
// scheduled and carried in its user info, so nothing has to be worked out again when it is opened:
// the digest opens the commitments list when something is behind, and the budget when the only
// outstanding figure is unallocated income.

extension Notification.Name {
    /// Posted when a reminder with a destination is opened. The payload is the destination's raw
    /// value under `ReminderNotificationKind.destinationKey`.
    static let accountNotificationDestination = Notification.Name("account.notification.destination")
}

/// The notification centre's delegate. It holds no product rules: it reads what the scheduler wrote
/// and hands it to the app. Retained for the process lifetime by being the centre's delegate, which
/// is what keeps it alive.
final class NotificationRouterDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = NotificationRouterDelegate()

    /// A reminder is worth showing while the app is open: it is the notification the person asked
    /// for, not noise from a background refresh.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        if let action = DueReminderAction(rawValue: response.actionIdentifier) {
            let info = response.notification.request.content.userInfo
            guard let id = (info[DueReminderCategory.commitmentKey] as? String).flatMap(UUID.init(uuidString:)),
                  let iso = info[DueReminderCategory.dateKey] as? String,
                  let date = try? CivilDate(iso8601: iso) else { return }
            await DueReminderActionHandler.handle(action, commitmentID: id, date: date)
            return
        }
        guard let raw = response.notification.request.content.userInfo[ReminderNotificationKind.destinationKey] as? String,
              WeeklyDigestDestination(rawValue: raw) != nil else { return }
        await MainActor.run {
            NotificationCenter.default.post(
                name: .accountNotificationDestination,
                object: nil,
                userInfo: [ReminderNotificationKind.destinationKey: raw]
            )
        }
    }
}
