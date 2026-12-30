import Foundation
import Testing
@testable import Account

/// #470: the timings screen groups the file rather than listing it. These pin the grouping, because
/// the screen's value is that a person can find a step, and a grouping that reorders or drops a line
/// would hide exactly what the file exists to say.
struct WalkthroughTimingsSummaryTests {
    private let stamp = "2026-12-29T08:00:00Z"

    private func line(_ name: String, _ milliseconds: Double? = nil) -> String {
        guard let milliseconds else { return "\(stamp) \(name)" }
        return "\(stamp) \(name) \(String(format: "%.1f", milliseconds))ms"
    }

    @Test func everyMeasuredStepIsListedInAnswerOrderEvenWithNothingRecorded() {
        let summary = WalkthroughTimingsSummary(lines: [])
        #expect(summary.steps.map(\.name) == WalkthroughSignposts.Step.all.map { String(describing: $0) })
        #expect(summary.steps.allSatisfy { !$0.isRecorded })
        #expect(summary.steps.allSatisfy { $0.count == 0 })
        #expect(summary.markers.isEmpty)
        #expect(summary.lineCount == 0)
    }

    @Test func aStepReadsItsLatestValueAndHowManyTimesItWasRecorded() {
        let summary = WalkthroughTimingsSummary(lines: [
            line("answer-total", 812.0),
            line("answer-write", 40.5),
            line("answer-total", 109.4)
        ])
        let total = summary.steps.first { $0.name == "answer-total" }
        #expect(total?.milliseconds == 109.4)
        #expect(total?.count == 2)
        let write = summary.steps.first { $0.name == "answer-write" }
        #expect(write?.milliseconds == 40.5)
        #expect(write?.count == 1)
        #expect(summary.markers.isEmpty)
        #expect(summary.lineCount == 3)
    }

    @Test func markersAndAnythingUnrecognisedAreKeptNewestFirst() {
        let summary = WalkthroughTimingsSummary(lines: [
            line("logging-enabled"),
            line("answer-total", 812.0),
            line("restore"),
            line("note-focus-gained"),
            "a line this screen cannot read"
        ])
        #expect(summary.markers.count == 4)
        #expect(summary.markers.first == "a line this screen cannot read")
        #expect(summary.markers.contains(line("logging-enabled")))
        #expect(summary.markers.contains(line("restore")))
        #expect(summary.markers.contains(line("note-focus-gained")))
        #expect(summary.lineCount == 5)
    }

    @Test func aMarkerIsNeverCountedAsAStep() {
        let summary = WalkthroughTimingsSummary(lines: [line("main-thread-stall", 240.0)])
        #expect(summary.steps.allSatisfy { $0.count == 0 })
        #expect(summary.markers == [line("main-thread-stall", 240.0)])
    }

    @Test func aStepLineWithoutAReadingIsStillAStepButHasNoValue() {
        let summary = WalkthroughTimingsSummary(lines: [line("snapshot-publish")])
        let publish = summary.steps.first { $0.name == "snapshot-publish" }
        #expect(publish?.count == 1)
        #expect(publish?.milliseconds == nil)
        #expect(summary.markers.isEmpty)
    }
}
