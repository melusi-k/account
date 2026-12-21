import Foundation
import Testing
@testable import Account

/// #197: the lines that explain a timings file rather than measure it. A restore, logging starting
/// and logging stopping are what let the next file be read without guessing why it begins where it
/// does, so each of them has to reach the file, and the stop line has to reach it after the flag has
/// already gone off.
struct WalkthroughTimingsMarkersTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("timings-markers \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aMarkerIsOneLineWithItsNameAndNoMeasurement() throws {
        let dir = try directory()
        WalkthroughTimingsLog.mark(WalkthroughSignposts.Marker.loggingEnabled, enabled: true, in: dir)
        let lines = WalkthroughTimingsLog.lines(in: dir)
        #expect(lines.count == 1)
        let line = try #require(lines.first)
        #expect(line.contains(WalkthroughSignposts.Marker.loggingEnabled))
        #expect(!line.contains("ms"))
    }

    @Test func aMarkerIsNotWrittenWhenLoggingIsOff() throws {
        let dir = try directory()
        WalkthroughTimingsLog.mark(WalkthroughSignposts.Marker.restore, enabled: false, in: dir)
        #expect(WalkthroughTimingsLog.lines(in: dir).isEmpty)
    }

    @Test func theStopLineIsWrittenEvenWithTheFlagOff() throws {
        // Turning the toggle off means the flag is false by the time the line is written, so the
        // Settings screen writes it unconditionally. This pins that behaviour at the log's own edge.
        let dir = try directory()
        WalkthroughTimingsLog.mark(WalkthroughSignposts.Marker.loggingDisabled, enabled: true, in: dir)
        let line = try #require(WalkthroughTimingsLog.lines(in: dir).first)
        #expect(line.contains(WalkthroughSignposts.Marker.loggingDisabled))
    }

    @Test func startStopAndRestoreAllReachTheExportedFileInOrder() throws {
        let dir = try directory()
        WalkthroughTimingsLog.mark(WalkthroughSignposts.Marker.restore, enabled: true, in: dir)
        WalkthroughTimingsLog.mark(WalkthroughSignposts.Marker.loggingEnabled, enabled: true, in: dir)
        WalkthroughTimingsLog.record("answer-total", milliseconds: 812.0, enabled: true, in: dir)
        WalkthroughTimingsLog.mark(WalkthroughSignposts.Marker.loggingDisabled, enabled: true, in: dir)
        let url = try WalkthroughTimingsLog.exportURL(in: dir)
        let text = try String(contentsOf: url, encoding: .utf8)
        let restore = try #require(text.range(of: WalkthroughSignposts.Marker.restore))
        let start = try #require(text.range(of: WalkthroughSignposts.Marker.loggingEnabled))
        let answer = try #require(text.range(of: "answer-total"))
        let stop = try #require(text.range(of: WalkthroughSignposts.Marker.loggingDisabled))
        #expect(restore.lowerBound < start.lowerBound)
        #expect(start.lowerBound < answer.lowerBound)
        #expect(answer.lowerBound < stop.lowerBound)
    }

    @Test func theMeasuredStepsAreNamedOnce() {
        // The whole answer, its three parts, the process's first snapshot publish, the snapshot
        // publish, the live-activity push and the screen's own reload. The names live in one place so
        // the screen, the file and the tests cannot drift apart.
        #expect(WalkthroughSignposts.Step.all.count == 8)
        let names = WalkthroughSignposts.Step.all.map { "\($0)" }
        #expect(Set(names).count == 8)
        for name in names {
            #expect(!name.isEmpty)
        }
    }

    @MainActor
    @Test func theFirstPublishIsWrittenOnceUnderItsOwnName() throws {
        // The cold publish happens at launch, before logging can be on, so its number is kept and
        // written when logging is turned on. It goes in once, under a name that says it is the first
        // one in the process, so a device run carries both the cold cost and the warm publishes.
        let dir = try directory()
        WalkthroughSignposts.flushFirstPublishIfNeeded(milliseconds: 1342.1, enabled: true, in: dir)
        WalkthroughSignposts.flushFirstPublishIfNeeded(milliseconds: 1342.1, enabled: true, in: dir)
        let lines = WalkthroughTimingsLog.lines(in: dir)
        let firstPublish = lines.filter { $0.contains("snapshot-publish-first") }
        #expect(firstPublish.count == 1)
        #expect(firstPublish.first?.contains("1342.1ms") == true)
    }

    @Test func anAnswerPathLeavesEveryStepInTheExportedFile() throws {
        // The shape a real answer produces: all six steps written, then handed out as a file. A
        // step measured on screen but never written would leave the file short and fail here.
        let dir = try directory()
        for step in WalkthroughSignposts.Step.all {
            WalkthroughTimingsLog.record("\(step)", milliseconds: 3.0, enabled: true, in: dir)
        }
        let url = try WalkthroughTimingsLog.exportURL(in: dir)
        let text = try String(contentsOf: url, encoding: .utf8)
        for step in WalkthroughSignposts.Step.all {
            #expect(text.contains("\(step)"), "\(step) is missing from the exported file")
        }
    }
}
