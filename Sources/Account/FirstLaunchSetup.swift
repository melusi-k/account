import Foundation

/// Testable decisions behind the first-launch setup screen (Stage 2 verification
/// work package): which currency a fresh install starts with, when the setup may
/// finish, and which UserDefaults keys carry the lifecycle.
enum FirstLaunchSetup {
    static let accountingDayKey = "accountingDay"
    static let primaryCurrencyCodeKey = "primaryCurrencyCode"
    static let completionFlagKey = "hasCompletedFirstLaunchSetup"

    /// The supported currency the device region suggests, if any.
    static func deviceRegionCurrency(locale: Locale = .current) -> String? {
        guard let code = locale.currency?.identifier,
              CurrencyPrecision.minorUnit(for: code) != nil else { return nil }
        return code
    }

    /// The currency a completed setup stores. An explicit picker selection wins;
    /// otherwise the device region's supported currency is the default. Returns nil
    /// when neither exists, which is exactly the case the setup may not finish in:
    /// the user must pick a currency explicitly instead of continuing with it unset.
    static func resolvedPrimaryCurrency(selection: String, deviceRegion: String?) -> String? {
        if CurrencyPrecision.minorUnit(for: selection) != nil {
            return selection
        }
        return deviceRegion
    }

    /// Setup may finish only when a primary currency can be resolved.
    static func canFinish(selection: String, deviceRegion: String?) -> Bool {
        resolvedPrimaryCurrency(selection: selection, deviceRegion: deviceRegion) != nil
    }

    /// Whether a previous launch finished the setup. The shell uses this to decide
    /// whether the setup sheet appears.
    static func hasCompletedSetup(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: completionFlagKey)
    }
}
