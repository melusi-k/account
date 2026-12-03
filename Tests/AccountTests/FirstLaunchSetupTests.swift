import Foundation
import Testing
@testable import Account

/// Stage 2 verification work package: the complete first-launch lifecycle and the
/// mandatory-currency rule when the device region offers no supported currency.
struct FirstLaunchSetupTests {
    private func freshDefaults() -> UserDefaults? {
        let suite = "FirstLaunchSetupTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: suite)
    }

    @Test
    func explicitSelectionWinsOverDeviceRegion() {
        #expect(FirstLaunchSetup.resolvedPrimaryCurrency(selection: "EUR", deviceRegion: "USD") == "EUR")
    }

    @Test
    func deviceRegionIsTheDefaultWhenNothingIsSelected() {
        #expect(FirstLaunchSetup.resolvedPrimaryCurrency(selection: "", deviceRegion: "ZAR") == "ZAR")
    }

    @Test
    func unsupportedSelectionFallsBackToDeviceRegion() {
        #expect(FirstLaunchSetup.resolvedPrimaryCurrency(selection: "XXX", deviceRegion: "USD") == "USD")
    }

    @Test
    func noSelectionAndNoSupportedDeviceRegionResolvesNothing() {
        #expect(FirstLaunchSetup.resolvedPrimaryCurrency(selection: "", deviceRegion: nil) == nil)
        #expect(FirstLaunchSetup.resolvedPrimaryCurrency(selection: "XXX", deviceRegion: nil) == nil)
    }

    @Test
    func finishRequiresAResolvedCurrency() {
        #expect(FirstLaunchSetup.canFinish(selection: "", deviceRegion: "USD"))
        #expect(FirstLaunchSetup.canFinish(selection: "ZAR", deviceRegion: nil))
        #expect(!FirstLaunchSetup.canFinish(selection: "", deviceRegion: nil))
        #expect(!FirstLaunchSetup.canFinish(selection: "XXX", deviceRegion: nil))
    }

    @Test
    func deviceRegionCurrencyRejectsUnsupportedRegionCurrencies() {
        #expect(FirstLaunchSetup.deviceRegionCurrency(locale: Locale(identifier: "en_US")) == "USD")
        // A locale without a usable supported currency resolves to nil rather than
        // storing an unsupported code.
        let supported = Set(CurrencyPrecision.supportedCodes)
        if let code = FirstLaunchSetup.deviceRegionCurrency(locale: .current) {
            #expect(supported.contains(code))
        }
    }

    @Test
    func completeLifecyclePersistsAndDoesNotRepeat() throws {
        let defaults = try #require(freshDefaults())

        // Fresh install: setup not completed, nothing stored.
        #expect(!FirstLaunchSetup.hasCompletedSetup(defaults: defaults))
        #expect(defaults.string(forKey: FirstLaunchSetup.primaryCurrencyCodeKey) == nil)

        // First launch with an unsupported device region: finishing is blocked
        // until the user picks a currency.
        #expect(!FirstLaunchSetup.canFinish(selection: "", deviceRegion: nil))

        // The user picks ZAR and saves; the app stores the resolved currency, the
        // accounting day and the completion flag.
        let currency = try #require(FirstLaunchSetup.resolvedPrimaryCurrency(selection: "ZAR", deviceRegion: nil))
        defaults.set(25, forKey: FirstLaunchSetup.accountingDayKey)
        defaults.set(currency, forKey: FirstLaunchSetup.primaryCurrencyCodeKey)
        defaults.set(true, forKey: FirstLaunchSetup.completionFlagKey)

        // Later launches: the setup is complete and the stored values round-trip.
        #expect(FirstLaunchSetup.hasCompletedSetup(defaults: defaults))
        #expect(defaults.integer(forKey: FirstLaunchSetup.accountingDayKey) == 25)
        #expect(defaults.string(forKey: FirstLaunchSetup.primaryCurrencyCodeKey) == "ZAR")
    }
}
