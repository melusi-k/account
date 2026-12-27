import Foundation

/// What the app hides wherever the phone can show it while locked: widget rows, the Live Activity
/// and reminder notifications (#383).
///
/// The setting is stored as an override rather than a plain flag, so a person who has never touched
/// it follows app lock: names are hidden while app lock is on, and shown while it is off. Choosing
/// it explicitly wins either way, so turning app lock off does not quietly start publishing names
/// again for someone who asked for them to be hidden.
enum PrivacyPreferences {
    static let hideNamesOnLockScreenKey = "hideNamesOnLockScreen"

    /// The answer for a stored override and the app-lock setting behind it. No stored value means
    /// "follow app lock", which is what a person gets without choosing anything.
    static func hidesNames(stored: Bool?, appLockEnabled: Bool) -> Bool {
        stored ?? appLockEnabled
    }

    /// Reads the preference the way the app stores it.
    static func hidesNames(in defaults: UserDefaults) -> Bool {
        hidesNames(
            stored: defaults.object(forKey: hideNamesOnLockScreenKey) as? Bool,
            appLockEnabled: defaults.bool(forKey: AppLockPreferences.enabledKey)
        )
    }
}
