import Foundation
import LocalAuthentication
import Observation

/// How long the app may stay in the background before it asks for authentication
/// again (BL-10, Decisions 36-38). The setting is only meaningful while app lock is on.
enum AppLockTimeout: String, CaseIterable, Identifiable, Sendable {
    case immediately
    case oneMinute
    case fiveMinutes

    static let storageKey = "appLockTimeout"

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .immediately: 0
        case .oneMinute: 60
        case .fiveMinutes: 300
        }
    }

    var label: String {
        switch self {
        case .immediately: "Immediately"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        }
    }

    /// An unknown stored value falls back to the strictest setting.
    static func resolve(_ stored: String) -> AppLockTimeout {
        AppLockTimeout(rawValue: stored) ?? .immediately
    }
}

enum AppLockPreferences {
    static let enabledKey = "appLockEnabled"
}

/// Pure lock-timing rule. Fails closed: with app lock on, an unknown or
/// backwards-moving background time locks.
enum AppLockPolicy {
    static func shouldLockOnReturn(
        enabled: Bool,
        timeout: AppLockTimeout,
        backgroundedAt: Date?,
        now: Date
    ) -> Bool {
        guard enabled else { return false }
        guard let backgroundedAt else { return true }
        let elapsed = now.timeIntervalSince(backgroundedAt)
        if elapsed < 0 { return true }
        return elapsed >= timeout.seconds
    }
}

enum AppAuthenticationResult: Equatable, Sendable {
    case success
    case failed
    case unavailable
}

/// The system authentication seam. The real implementation uses the device owner's
/// biometrics with the system passcode fallback; the app never has its own
/// passcode or failed-attempt policy (Decisions 36-38).
protocol AppAuthenticating: Sendable {
    func canAuthenticate() -> Bool
    func authenticate(reason: String) async -> AppAuthenticationResult
}

struct LiveAppAuthenticator: AppAuthenticating {
    func canAuthenticate() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func authenticate(reason: String) async -> AppAuthenticationResult {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .unavailable
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason
            )
            return success ? .success : .failed
        } catch {
            return .failed
        }
    }
}

enum AppLockEnvironment {
    static func makeAuthenticator() -> any AppAuthenticating {
        #if DEBUG
        if let mode = UserDefaults.standard.string(forKey: "uiTestAuthentication"),
           let stub = UITestAppAuthenticator(mode: mode) {
            return stub
        }
        #endif
        return LiveAppAuthenticator()
    }

    /// Debug-only reset used by UI tests so a lock left on by one test cannot lock the next.
    static func resetForUITestsIfRequested(defaults: UserDefaults = .standard) {
        #if DEBUG
        if defaults.bool(forKey: "uiTestResetAppLock") {
            defaults.removeObject(forKey: AppLockPreferences.enabledKey)
            defaults.removeObject(forKey: AppLockTimeout.storageKey)
        }
        #endif
    }
}

#if DEBUG
/// Fixed-answer authenticator for UI tests, selected by `-uiTestAuthentication
/// <success|fail|unavailable>`. Compiled out of Release.
struct UITestAppAuthenticator: AppAuthenticating {
    let result: AppAuthenticationResult

    init?(mode: String) {
        switch mode {
        case "success": result = .success
        case "fail": result = .failed
        case "unavailable": result = .unavailable
        default: return nil
        }
    }

    func canAuthenticate() -> Bool { result != .unavailable }

    func authenticate(reason: String) async -> AppAuthenticationResult { result }
}
#endif

enum AppPhase: Equatable, Sendable {
    case active
    case inactive
    case background
}

/// Owns the privacy shield and the lock state.
///
/// - The shield (neutral screen, no commitment names, amounts or notes) covers the
///   app whenever it is not active, whether or not app lock is on (AC-041, AC-046).
/// - With app lock on, the app starts locked, and locks when it returns from the
///   background after the selected timeout (AC-046, AC-056).
/// - It fails closed: if system authentication is unavailable the app stays locked.
@MainActor
@Observable
final class AppLockCoordinator {
    private(set) var isLocked: Bool
    private(set) var isObscured = false
    private(set) var statusMessage = ""

    @ObservationIgnored private var backgroundedAt: Date?
    @ObservationIgnored private var isAuthenticating = false
    @ObservationIgnored private let authenticator: any AppAuthenticating
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date

    init(
        authenticator: any AppAuthenticating,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = { Date() }
    ) {
        self.authenticator = authenticator
        self.defaults = defaults
        self.now = now
        // A fresh launch with app lock on always starts locked (AC-056 relaunch).
        self.isLocked = defaults.bool(forKey: AppLockPreferences.enabledKey)
    }

    var isEnabled: Bool { defaults.bool(forKey: AppLockPreferences.enabledKey) }

    var timeout: AppLockTimeout {
        AppLockTimeout.resolve(defaults.string(forKey: AppLockTimeout.storageKey) ?? "")
    }

    /// Whether the device can authenticate at all. Turning app lock on is refused when
    /// it cannot, instead of locking the user out (fail closed on enable).
    var canEnable: Bool { authenticator.canAuthenticate() }

    func phaseChanged(to phase: AppPhase) {
        guard !isAuthenticating else { return }
        switch phase {
        case .inactive:
            isObscured = true
        case .background:
            isObscured = true
            if backgroundedAt == nil { backgroundedAt = now() }
        case .active:
            if let started = backgroundedAt {
                if AppLockPolicy.shouldLockOnReturn(
                    enabled: isEnabled,
                    timeout: timeout,
                    backgroundedAt: started,
                    now: now()
                ) {
                    isLocked = true
                }
                backgroundedAt = nil
            }
            isObscured = false
        }
    }

    /// Asks the system to authenticate. Success unlocks; anything else keeps the app locked.
    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        let result = await authenticator.authenticate(reason: "Unlock account")
        isAuthenticating = false
        switch result {
        case .success:
            isLocked = false
            isObscured = false
            statusMessage = ""
        case .failed:
            statusMessage = "Authentication did not succeed. Try again."
        case .unavailable:
            statusMessage = "Set a device passcode in iOS Settings to unlock account."
        }
    }
}
