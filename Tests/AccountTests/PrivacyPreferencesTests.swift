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

    @Test func theRowAndThePreferenceChangeTogether() throws {
        let suiteName = "hide-names-setting-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: AppLockPreferences.enabledKey)
        var setting = HideNamesSetting(defaults: defaults)
        #expect(setting.value, "with app lock on and nothing chosen, the row shows on")

        setting.set(false)
        // The shown value and the stored preference change in the same call, which is what makes a
        // tap visible at once instead of at the next redraw of something else.
        #expect(setting.value == false, "the row shows the new value straight after the tap")
        #expect(PrivacyPreferences.hidesNames(in: defaults) == false)
        #expect(defaults.object(forKey: PrivacyPreferences.hideNamesOnLockScreenKey) as? Bool == false)

        setting.set(true)
        #expect(setting.value)
        #expect(PrivacyPreferences.hidesNames(in: defaults))

        // App lock changing underneath re-reads the answer, and an explicit choice still wins.
        defaults.set(false, forKey: AppLockPreferences.enabledKey)
        setting.syncFromPreferences()
        #expect(setting.value, "an explicit on stays on when app lock goes off")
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
