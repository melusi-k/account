import Foundation

/// Live Activity engine (BL-12, Decisions 60-77, 95, 100). All policy lives here as pure,
/// unit-testable logic; ActivityKit is isolated behind `LiveActivityDriver` so tests never
/// touch it. The Lock Screen and Dynamic Island presentation itself is the widget extension's
/// and arrives with the S5-C2 target work.

/// What the Live Activity may ever show (Decisions 61-62): the accounting period label, the
/// account status and the progress count. Never an amount, never a note.
struct LiveActivityContent: Equatable, Sendable {
    var periodLabel: String
    var status: LiveActivityAccountStatus
    var answered: Int
    var total: Int

    enum LiveActivityAccountStatus: String, Equatable, Sendable {
        case inProgress = "In progress"
        case completed = "Completed"
    }
}

/// The state the controller persists so launches, dismissals and re-enables behave the same
/// across app restarts (Decisions 68, 72).
struct LiveActivityState: Codable, Equatable, Sendable {
    /// The working-account session the current activity belongs to, if one is running.
    var activeSessionID: UUID?
    /// Sessions the user dismissed the activity for. Respected until the session ends or the
    /// user explicitly re-enables Live Activities during that same session (Decisions 68, 95).
    var dismissedSessionIDs: [UUID] = []
    /// The session whose activity was ended on completion, so a relaunch does not restart it.
    var completedSessionIDs: [UUID] = []
}

/// What the controller wants the platform to do. The ActivityKit driver translates these.
enum LiveActivityCommand: Equatable, Sendable {
    case start(sessionID: UUID, content: LiveActivityContent)
    case update(content: LiveActivityContent)
    /// End now (user switched the feature off).
    case endNow
    /// End after the completed state has been visible for the dismissal window
    /// (Decision 100: 15 minutes on the Lock Screen).
    case endAfterDelay(content: LiveActivityContent, minutes: Int)
    case nothing
}

/// The ActivityKit boundary the controller needs. The real driver wraps
/// Activity<AccountActivityAttributes>; tests use a fake. Executing the returned commands
/// (ActivityKit's end is async, so it cannot sit behind this sync protocol) is the
/// coordinator's job. `activityIsVisible` reports whether the system still shows the activity,
/// which is how a manual Lock Screen dismissal is observed.
protocol LiveActivityDriver {
    var isAvailable: Bool { get }
    var activityIsVisible: Bool { get }
}

/// User preference storage (Decisions 70, 72): a plain persisted on/off, never reset by a new
/// period.
enum LiveActivityPreferences {
    static let enabledKey = "liveActivitiesEnabled"

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        // Default on: Decision 69 starts the activity when accounting begins unless the user
        // turned the feature off; there is no separate opt-in prompt at session start.
        defaults.object(forKey: enabledKey) == nil ? true : defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool, in defaults: UserDefaults) {
        defaults.set(enabled, forKey: enabledKey)
    }
}

enum LiveActivityController {
    static let completionDismissalMinutes = 15

    /// The user begins a monthly-accounting session (Decisions 65, 69).
    static func sessionBegan(
        state: inout LiveActivityState,
        sessionID: UUID,
        content: LiveActivityContent,
        enabled: Bool,
        driver: LiveActivityDriver
    ) -> LiveActivityCommand {
        guard enabled, driver.isAvailable else { return .nothing }
        guard !state.dismissedSessionIDs.contains(sessionID) else { return .nothing }
        guard !state.completedSessionIDs.contains(sessionID) else { return .nothing }
        // Reopening a session whose activity is already running refreshes it; the activity
        // outlives the app, so a relaunch must not end and restart it.
        guard state.activeSessionID != sessionID else { return .update(content: content) }
        state.activeSessionID = sessionID
        return .start(sessionID: sessionID, content: content)
    }

    /// Relevant account data changed during the session (Decision 63: change-triggered).
    static func progressChanged(
        state: inout LiveActivityState,
        sessionID: UUID,
        content: LiveActivityContent
    ) -> LiveActivityCommand {
        guard state.activeSessionID == sessionID else { return .nothing }
        return .update(content: content)
    }

    /// The system no longer shows the activity while the session is active: the user dismissed
    /// it. Record the dismissal and leave it alone for the rest of the session (Decision 68).
    static func reconcileVisibility(
        state: inout LiveActivityState,
        sessionID: UUID,
        driver: LiveActivityDriver
    ) -> LiveActivityCommand {
        guard state.activeSessionID == sessionID, !driver.activityIsVisible else { return .nothing }
        if !state.dismissedSessionIDs.contains(sessionID) {
            state.dismissedSessionIDs.append(sessionID)
        }
        state.activeSessionID = nil
        return .nothing
    }

    /// The user completed the monthly account (Decisions 66, 100): show the completed state,
    /// then end after the dismissal window.
    static func sessionCompleted(
        state: inout LiveActivityState,
        sessionID: UUID,
        content: LiveActivityContent
    ) -> LiveActivityCommand {
        if !state.completedSessionIDs.contains(sessionID) {
            state.completedSessionIDs.append(sessionID)
        }
        state.dismissedSessionIDs.removeAll { $0 == sessionID }
        guard state.activeSessionID == sessionID else { return .nothing }
        state.activeSessionID = nil
        return .endAfterDelay(content: content, minutes: completionDismissalMinutes)
    }

    /// The user switched the in-app preference (Decisions 70, 71, 95).
    static func preferenceChanged(
        state: inout LiveActivityState,
        enabled: Bool,
        sessionID: UUID?,
        content: LiveActivityContent,
        driver: LiveActivityDriver
    ) -> LiveActivityCommand {
        if !enabled {
            // Decision 71: disabling ends the current activity immediately. The dismissal is
            // the user's own, so the session does not become "dismissed": turning the feature
            // back on during the same session restarts it (Decision 95).
            guard state.activeSessionID != nil else { return .nothing }
            state.activeSessionID = nil
            return .endNow
        }
        // Decision 95: re-enabling during an active session starts the session's single
        // activity, clearing any recorded dismissal for it.
        guard let sessionID,
              !state.completedSessionIDs.contains(sessionID),
              driver.isAvailable
        else { return .nothing }
        state.dismissedSessionIDs.removeAll { $0 == sessionID }
        state.activeSessionID = sessionID
        return .start(sessionID: sessionID, content: content)
    }

    // MARK: Persistence

    static func state(in defaults: UserDefaults) -> LiveActivityState {
        guard let data = defaults.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(LiveActivityState.self, from: data)
        else { return LiveActivityState() }
        return state
    }

    static func saveState(_ state: LiveActivityState, in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(state), forKey: stateKey)
    }

    static let stateKey = "liveActivityState"
}
