import Foundation
import Testing
@testable import Account

/// #197: the stall probe's arithmetic and its gate.
///
/// The probe only measures while the diagnostic flag is on, and what it writes has to be a real gap
/// rather than a rounding artefact. Both halves are tested here, without waiting for a stall to
/// happen on a runner: the arithmetic directly, and the gate by starting and stopping it.
@MainActor
struct MainThreadStallProbeTests {
    @Test("A gap is measured in milliseconds, sub-second included")
    func gapIsMeasuredInMilliseconds() {
        let start = ContinuousClock.now
        let end = start + .milliseconds(250)
        #expect(abs(MainThreadStallProbe.milliseconds(from: start, to: end) - 250) < 1)
    }

    @Test("A whole second and a part is not rounded down to the second")
    func gapAcrossASecondKeepsItsRemainder() {
        let start = ContinuousClock.now
        let end = start + .milliseconds(1250)
        #expect(abs(MainThreadStallProbe.milliseconds(from: start, to: end) - 1250) < 1)
    }

    @Test("The probe stays off when the diagnostic flag is off")
    func probeStaysOffWithoutTheFlag() {
        MainThreadStallProbe.stop()
        MainThreadStallProbe.startIfEnabled(enabled: false)
        #expect(MainThreadStallProbe.isRunning == false)
    }

    @Test("The probe starts once when the flag is on, and stops")
    func probeStartsAndStops() {
        MainThreadStallProbe.stop()
        MainThreadStallProbe.startIfEnabled(enabled: true)
        #expect(MainThreadStallProbe.isRunning)

        // A second start must not leave a second ticker behind.
        MainThreadStallProbe.startIfEnabled(enabled: true)
        #expect(MainThreadStallProbe.isRunning)

        MainThreadStallProbe.stop()
        #expect(MainThreadStallProbe.isRunning == false)
    }
}
