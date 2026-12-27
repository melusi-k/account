import Foundation

/// The lock-screen naming setting as the Settings row drives it (#383).
///
/// The row is a switch, so what it shows and what the app stores have to move in the same step.
/// Reading the preference through a bare closure left the switch showing its old value after a tap,
/// because nothing in the view watched that key. Here the shown value and the stored value change
/// together, in one call, and a test can prove it without a UI harness.
struct HideNamesSetting {
    /// What the row shows.
    private(set) var value: Bool

    private let defaults: UserDefaults

    /// Reads the answer the app would give now: the stored override, or app lock when the person
    /// has not chosen.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.value = PrivacyPreferences.hidesNames(in: defaults)
    }

    /// A tap. The shown value changes first and the preference follows in the same call, so the row
    /// can never show one thing while the app holds another.
    mutating func set(_ newValue: Bool) {
        value = newValue
        defaults.set(newValue, forKey: PrivacyPreferences.hideNamesOnLockScreenKey)
    }

    /// Re-reads after something else changed the answer, such as app lock being switched.
    mutating func syncFromPreferences() {
        value = PrivacyPreferences.hidesNames(in: defaults)
    }
}
