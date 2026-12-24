import Foundation
import Testing
@testable import Account

/// The lock-screen naming rule (#383): the stored value is an override, and with no stored value
/// the answer follows app lock.
struct PrivacyPreferencesTests {
    @Test func withNothingStoredTheAnswerFollowsAppLock() {
        #expect(PrivacyPreferences.hidesNames(stored: nil, appLockEnabled: true))
        #expect(PrivacyPreferences.hidesNames(stored: nil, appLockEnabled: false) == false)
    }

    @Test func aStoredChoiceWinsEitherWay() {
        // Someone who hid names keeps them hidden after turning app lock off.
        #expect(PrivacyPreferences.hidesNames(stored: true, appLockEnabled: false))
        // And someone who chose to show them keeps that while app lock is on.
        #expect(PrivacyPreferences.hidesNames(stored: false, appLockEnabled: true) == false)
    }

    @Test func theStoredAnswerIsReadFromDefaults() throws {
        let suiteName = "privacy-preference-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: AppLockPreferences.enabledKey)
        #expect(PrivacyPreferences.hidesNames(in: defaults))

        defaults.set(false, forKey: PrivacyPreferences.hideNamesOnLockScreenKey)
        #expect(PrivacyPreferences.hidesNames(in: defaults) == false)

        defaults.removeObject(forKey: PrivacyPreferences.hideNamesOnLockScreenKey)
        #expect(PrivacyPreferences.hidesNames(in: defaults))
    }
}
