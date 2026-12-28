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

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("stall-probe-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // The file is the thing the owner reads. One line per hiccup filled it during a real run and
    // pushed the measured steps out of it, so what is written is bounded on purpose and these
    // cases hold that boundary.

    @Test("A hiccup is held in memory, not written, so the file keeps room for the measured steps")
    func aHiccupIsHeldRatherThanWritten() {
        MainThreadStallProbe.resetRecentStalls()
        let directory = temporaryDirectory()
        WalkthroughTimingsLog.clear(in: directory)

        MainThreadStallProbe.note(gapMilliseconds: 260)

        #expect(WalkthroughTimingsLog.lines(in: directory).isEmpty)
        #expect(MainThreadStallProbe.recentStalls.count == 1)
    }

    @Test("Even a long gap is written only beside the event it explains, never on its own")
    func aLongGapWaitsForItsEvent() {
        MainThreadStallProbe.resetRecentStalls()
        let directory = temporaryDirectory()
        WalkthroughTimingsLog.clear(in: directory)
        let now = Date()

        MainThreadStallProbe.note(gapMilliseconds: 1400, at: now)
        // A run whose note field is never focused must add nothing to the file: the measured steps
        // are what the timings screen is for, and a page of stalls moves them out of reach.
        #expect(WalkthroughTimingsLog.lines(in: directory).isEmpty)

        let written = MainThreadStallProbe.recordWorstRecentStall(before: now, enabled: true, in: directory)

        #expect(written == 1400)
        let lines = WalkthroughTimingsLog.lines(in: directory)
        #expect(lines.count == 1)
        #expect(lines.first?.contains("main-thread-stall 1400.0ms") == true)
    }

    @Test("The held gaps are bounded, so a busy session cannot grow them without limit")
    func theHeldGapsAreBounded() {
        MainThreadStallProbe.resetRecentStalls()
        let directory = temporaryDirectory()
        WalkthroughTimingsLog.clear(in: directory)

        for step in 1...12 {
            MainThreadStallProbe.note(gapMilliseconds: 200 + Double(step))
        }

        #expect(MainThreadStallProbe.recentStalls.count == MainThreadStallProbe.recentLimit)
        #expect(MainThreadStallProbe.recentStalls.last?.milliseconds == 212)
        #expect(WalkthroughTimingsLog.lines(in: directory).isEmpty)
    }

    @Test("A focus loss writes the one gap that explains it, and forgets the rest")
    func aFocusLossWritesTheWorstRecentGap() {
        MainThreadStallProbe.resetRecentStalls()
        let directory = temporaryDirectory()
        WalkthroughTimingsLog.clear(in: directory)
        let now = Date()

        MainThreadStallProbe.note(gapMilliseconds: 200, at: now.addingTimeInterval(-0.2))
        MainThreadStallProbe.note(gapMilliseconds: 900, at: now.addingTimeInterval(-0.1))
        MainThreadStallProbe.note(gapMilliseconds: 300, at: now.addingTimeInterval(-0.05))

        let written = MainThreadStallProbe.recordWorstRecentStall(before: now, enabled: true, in: directory)

        #expect(written == 900)
        let lines = WalkthroughTimingsLog.lines(in: directory)
        #expect(lines.count == 1)
        #expect(lines.first?.contains("main-thread-stall 900.0ms") == true)
        #expect(MainThreadStallProbe.recentStalls.isEmpty)
    }

    @Test("A gap from before the window is not offered as the cause of a focus loss")
    func anOldGapIsNotBlamedForAFocusLoss() {
        MainThreadStallProbe.resetRecentStalls()
        let directory = temporaryDirectory()
        WalkthroughTimingsLog.clear(in: directory)
        let now = Date()

        MainThreadStallProbe.note(gapMilliseconds: 900, at: now.addingTimeInterval(-10))

        let written = MainThreadStallProbe.recordWorstRecentStall(before: now, enabled: true, in: directory)

        #expect(written == nil)
        #expect(WalkthroughTimingsLog.lines(in: directory).isEmpty)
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
