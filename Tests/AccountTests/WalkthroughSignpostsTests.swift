import Foundation
import Testing
@testable import Account

/// #197: the diagnostic signposts. They exist so one device run can say which step blocks the main
/// thread; they are off unless a diagnostic launch asks for them, and they never change what a
/// measured step does.
struct WalkthroughSignpostsTests {
    private struct InjectedFailure: Error {}

    @Test func theSignpostsAreOffUnlessADiagnosticRunAsksForThem() throws {
        let suite = try #require(UserDefaults(suiteName: "WalkthroughSignpostsTests.\(UUID().uuidString)"))
        #expect(WalkthroughSignposts.isEnabled(in: suite) == false)
        suite.set(true, forKey: WalkthroughSignposts.defaultsKey)
        #expect(WalkthroughSignposts.isEnabled(in: suite))
        suite.set(false, forKey: WalkthroughSignposts.defaultsKey)
        #expect(WalkthroughSignposts.isEnabled(in: suite) == false)
    }

    @Test func measuringReturnsWhatTheStepReturned() {
        let value = WalkthroughSignposts.measure("test-value") { 42 }
        #expect(value == 42)
    }

    @Test func measuringRethrowsWhatTheStepThrew() {
        #expect(throws: InjectedFailure.self) {
            try WalkthroughSignposts.measure("test-throw") { throw InjectedFailure() }
        }
    }
}
