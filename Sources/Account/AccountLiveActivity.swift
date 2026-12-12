import ActivityKit
import Foundation

/// The ActivityKit side of BL-12. `LiveActivityController` owns every policy decision; this
/// file only translates its commands into ActivityKit calls and reports platform state back.
/// The Lock Screen and Dynamic Island presentation is the widget extension's (S5-C2).

struct AccountActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var periodLabel: String
        var statusRawValue: String
        var answered: Int
        var total: Int

        /// Every entry answered, which is what the compact presentation shows as finished.
        ///
        /// Derived from the counts rather than from the account's status. A session can have every
        /// entry answered while the account is still open, because completing it is a separate act,
        /// and the compact glyph used to key off the status: at five answered of five it drew an
        /// empty circle beside "5/5", which reads as not started.
        var isComplete: Bool { total > 0 && answered >= total }
    }

    /// The working-account session this activity belongs to.
    var sessionID: UUID
}

extension LiveActivityContent {
    init(state: AccountActivityAttributes.ContentState) {
        periodLabel = state.periodLabel
        status = LiveActivityAccountStatus(rawValue: state.statusRawValue) ?? .inProgress
        answered = state.answered
        total = state.total
    }

    var contentState: AccountActivityAttributes.ContentState {
        AccountActivityAttributes.ContentState(
            periodLabel: periodLabel,
            statusRawValue: status.rawValue,
            answered: answered,
            total: total
        )
    }
}

/// Reports platform Live Activity state to the controller.
struct ActivityKitLiveActivityDriver: LiveActivityDriver {
    var isAvailable: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    var activityIsVisible: Bool {
        !Activity<AccountActivityAttributes>.activities.isEmpty
    }
}

/// Executes the controller's commands and persists its state. One activity at a time
/// (Decision 64): starting always ends whatever is running first.
@MainActor
final class AccountLiveActivityCoordinator {
    private let driver: LiveActivityDriver
    private let defaults: UserDefaults

    init(driver: LiveActivityDriver = ActivityKitLiveActivityDriver(), defaults: UserDefaults = .standard) {
        self.driver = driver
        self.defaults = defaults
    }

    /// The user began a monthly-accounting session (MonthlyAccountStore.begin succeeded).
    func sessionBegan(sessionID: UUID, content: LiveActivityContent) {
        var state = LiveActivityController.state(in: defaults)
        let command = LiveActivityController.sessionBegan(
            state: &state,
            sessionID: sessionID,
            content: content,
            enabled: LiveActivityPreferences.isEnabled(in: defaults),
            driver: driver
        )
        execute(command)
        LiveActivityController.saveState(state, in: defaults)
    }

    /// An answer changed the session's progress.
    func progressChanged(sessionID: UUID, content: LiveActivityContent) {
        var state = LiveActivityController.state(in: defaults)
        let command = LiveActivityController.progressChanged(state: &state, sessionID: sessionID, content: content)
        execute(command)
        LiveActivityController.saveState(state, in: defaults)
    }

    /// Called when the app becomes active: a vanished activity during an active session means
    /// the user dismissed it (Decision 68).
    func reconcileVisibility(sessionID: UUID) {
        var state = LiveActivityController.state(in: defaults)
        let command = LiveActivityController.reconcileVisibility(state: &state, sessionID: sessionID, driver: driver)
        execute(command)
        LiveActivityController.saveState(state, in: defaults)
    }

    /// The monthly account was completed (Decisions 66, 100).
    func sessionCompleted(sessionID: UUID, content: LiveActivityContent) {
        var state = LiveActivityController.state(in: defaults)
        let command = LiveActivityController.sessionCompleted(state: &state, sessionID: sessionID, content: content)
        execute(command)
        LiveActivityController.saveState(state, in: defaults)
    }

    /// The in-app toggle changed (Decisions 70, 71, 95). `content` is required to (re)start an
    /// activity for a live session; without it an enable does nothing.
    func preferenceChanged(enabled: Bool, sessionID: UUID?, content: LiveActivityContent?) {
        LiveActivityPreferences.setEnabled(enabled, in: defaults)
        var state = LiveActivityController.state(in: defaults)
        let command: LiveActivityCommand
        if enabled, sessionID != nil, content == nil {
            command = .nothing
        } else {
            command = LiveActivityController.preferenceChanged(
                state: &state,
                enabled: enabled,
                sessionID: sessionID,
                content: content ?? LiveActivityContent(periodLabel: "", status: .inProgress, answered: 0, total: 0),
                driver: driver
            )
        }
        execute(command)
        LiveActivityController.saveState(state, in: defaults)
    }

    private func execute(_ command: LiveActivityCommand) {
        switch command {
        case .nothing:
            break
        case .start(let sessionID, let content):
            // One at a time: end anything running, then request the new one, in that order.
            Task { await Self.restart(sessionID: sessionID, content: content) }
        case .update(let content):
            Task { await Self.updateAll(content) }
        case .endNow:
            Task { await Self.endAll() }
        case .endAfterDelay(let content, let minutes):
            let dismissal = Date().addingTimeInterval(TimeInterval(minutes * 60))
            Task { await Self.endAll(finalContent: content, dismissal: dismissal) }
        }
    }

    // The activity objects are only touched inside these nonisolated helpers, so no
    // main-actor-isolated Activity value is sent across an isolation boundary.
    private nonisolated static func endAll(
        finalContent: LiveActivityContent? = nil,
        dismissal: Date? = nil
    ) async {
        for activity in Activity<AccountActivityAttributes>.activities {
            if let finalContent, let dismissal {
                await activity.end(using: finalContent.contentState, dismissalPolicy: .after(dismissal))
            } else {
                await activity.end(dismissalPolicy: .immediate)
            }
        }
    }

    private nonisolated static func updateAll(_ content: LiveActivityContent) async {
        for activity in Activity<AccountActivityAttributes>.activities {
            await activity.update(using: content.contentState)
        }
    }

    private nonisolated static func restart(sessionID: UUID, content: LiveActivityContent) async {
        await endAll()
        let attributes = AccountActivityAttributes(sessionID: sessionID)
        let activityContent = ActivityContent(state: content.contentState, staleDate: nil)
        _ = try? Activity<AccountActivityAttributes>.request(
            attributes: attributes,
            content: activityContent,
            pushType: nil
        )
    }
}

enum LiveActivityEnvironment {
    @MainActor static let coordinator = AccountLiveActivityCoordinator()
}
