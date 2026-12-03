import Foundation
import Testing
@testable import Account

/// BL-10 (AC-041, AC-046, AC-056): lock timing, fail-closed behaviour and the privacy
/// shield, asserted with a stubbed system authenticator and an injected clock.
struct AppLockPolicyTests {
    private let base = Date(timeIntervalSince1970: 1_000_000)

    @Test
    func lockOffNeverLocks() {
        #expect(!AppLockPolicy.shouldLockOnReturn(
            enabled: false, timeout: .immediately, backgroundedAt: base, now: base.addingTimeInterval(9_999)
        ))
    }

    @Test
    func immediateLocksOnAnyReturn() {
        #expect(AppLockPolicy.shouldLockOnReturn(
            enabled: true, timeout: .immediately, backgroundedAt: base, now: base
        ))
    }

    @Test
    func oneMinuteLocksOnlyAtOrAfterSixtySeconds() {
        #expect(!AppLockPolicy.shouldLockOnReturn(
            enabled: true, timeout: .oneMinute, backgroundedAt: base, now: base.addingTimeInterval(59)
        ))
        #expect(AppLockPolicy.shouldLockOnReturn(
            enabled: true, timeout: .oneMinute, backgroundedAt: base, now: base.addingTimeInterval(60)
        ))
    }

    @Test
    func fiveMinutesLocksOnlyAtOrAfterThreeHundredSeconds() {
        #expect(!AppLockPolicy.shouldLockOnReturn(
            enabled: true, timeout: .fiveMinutes, backgroundedAt: base, now: base.addingTimeInterval(299)
        ))
        #expect(AppLockPolicy.shouldLockOnReturn(
            enabled: true, timeout: .fiveMinutes, backgroundedAt: base, now: base.addingTimeInterval(300)
        ))
    }

    @Test
    func unknownBackgroundTimeAndBackwardsClockFailClosed() {
        #expect(AppLockPolicy.shouldLockOnReturn(
            enabled: true, timeout: .fiveMinutes, backgroundedAt: nil, now: base
        ))
        #expect(AppLockPolicy.shouldLockOnReturn(
            enabled: true, timeout: .fiveMinutes, backgroundedAt: base, now: base.addingTimeInterval(-10)
        ))
    }

    @Test
    func unknownStoredTimeoutResolvesToTheStrictestSetting() {
        #expect(AppLockTimeout.resolve("nonsense") == .immediately)
        #expect(AppLockTimeout.resolve("fiveMinutes") == .fiveMinutes)
    }
}

private struct StubAuthenticator: AppAuthenticating {
    let result: AppAuthenticationResult
    func canAuthenticate() -> Bool { result != .unavailable }
    func authenticate(reason: String) async -> AppAuthenticationResult { result }
}

private final class Clock: @unchecked Sendable {
    var current = Date(timeIntervalSince1970: 2_000_000)
}

@MainActor
struct AppLockCoordinatorTests {
    private func makeDefaults(enabled: Bool, timeout: AppLockTimeout) throws -> UserDefaults {
        let suite = "AppLockTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(enabled, forKey: AppLockPreferences.enabledKey)
        defaults.set(timeout.rawValue, forKey: AppLockTimeout.storageKey)
        return defaults
    }

    @Test
    func startsLockedWhenAppLockIsOnAndUnlockedWhenOff() throws {
        let on = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .success),
            defaults: try makeDefaults(enabled: true, timeout: .oneMinute)
        )
        let off = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .success),
            defaults: try makeDefaults(enabled: false, timeout: .oneMinute)
        )
        #expect(on.isLocked)
        #expect(!off.isLocked)
    }

    @Test
    func privacyShieldIsActiveWhenLeavingTheAppEvenWithLockOff() throws {
        let coordinator = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .success),
            defaults: try makeDefaults(enabled: false, timeout: .immediately)
        )
        coordinator.phaseChanged(to: .inactive)
        #expect(coordinator.isObscured)
        coordinator.phaseChanged(to: .background)
        #expect(coordinator.isObscured)
        coordinator.phaseChanged(to: .active)
        #expect(!coordinator.isObscured)
        #expect(!coordinator.isLocked)
    }

    @Test
    func returningWithinTheTimeoutStaysUnlockedAndAfterItLocks() async throws {
        let clock = Clock()
        let coordinator = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .success),
            defaults: try makeDefaults(enabled: true, timeout: .oneMinute),
            now: { clock.current }
        )
        await coordinator.unlock()
        #expect(!coordinator.isLocked)

        coordinator.phaseChanged(to: .background)
        clock.current.addTimeInterval(30)
        coordinator.phaseChanged(to: .active)
        #expect(!coordinator.isLocked)

        coordinator.phaseChanged(to: .background)
        clock.current.addTimeInterval(61)
        coordinator.phaseChanged(to: .active)
        #expect(coordinator.isLocked)
    }

    @Test
    func inactiveWithoutBackgroundNeverLocks() async throws {
        let coordinator = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .success),
            defaults: try makeDefaults(enabled: true, timeout: .immediately)
        )
        await coordinator.unlock()
        coordinator.phaseChanged(to: .inactive)
        coordinator.phaseChanged(to: .active)
        #expect(!coordinator.isLocked)
    }

    @Test
    func failedAuthenticationKeepsTheAppLockedWithAMessage() async throws {
        let coordinator = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .failed),
            defaults: try makeDefaults(enabled: true, timeout: .immediately)
        )
        await coordinator.unlock()
        #expect(coordinator.isLocked)
        #expect(!coordinator.statusMessage.isEmpty)
    }

    @Test
    func unavailableAuthenticationFailsClosedAndRefusesToEnable() async throws {
        let coordinator = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .unavailable),
            defaults: try makeDefaults(enabled: true, timeout: .immediately)
        )
        await coordinator.unlock()
        #expect(coordinator.isLocked)
        #expect(!coordinator.canEnable)
    }

    @Test
    func changingTheTimeoutAppliesWithoutRecreatingTheCoordinator() async throws {
        let clock = Clock()
        let defaults = try makeDefaults(enabled: true, timeout: .fiveMinutes)
        let coordinator = AppLockCoordinator(
            authenticator: StubAuthenticator(result: .success),
            defaults: defaults,
            now: { clock.current }
        )
        await coordinator.unlock()
        defaults.set(AppLockTimeout.oneMinute.rawValue, forKey: AppLockTimeout.storageKey)
        coordinator.phaseChanged(to: .background)
        clock.current.addTimeInterval(90)
        coordinator.phaseChanged(to: .active)
        #expect(coordinator.isLocked)
    }
}
