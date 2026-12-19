import Foundation
import Testing
@testable import Account

/// #197: the timings file the Diagnostics screen hands out. A person with only a phone cannot read
/// the system log, so these lines are the copy that can actually reach whoever is diagnosing it.
struct WalkthroughTimingsLogTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("timings \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func nothingIsWrittenWhenTheFlagIsOff() throws {
        let dir = try directory()
        WalkthroughTimingsLog.record("answer-write", milliseconds: 12.5, enabled: false, in: dir)
        #expect(WalkthroughTimingsLog.lines(in: dir).isEmpty)
    }

    @Test func aRecordedStepIsOneLineWithItsNameAndTime() throws {
        let dir = try directory()
        WalkthroughTimingsLog.record("answer-write", milliseconds: 12.5, enabled: true, in: dir)
        let lines = WalkthroughTimingsLog.lines(in: dir)
        #expect(lines.count == 1)
        let line = try #require(lines.first)
        #expect(line.contains("answer-write"))
        #expect(line.contains("12.5ms"))
    }

    @Test func theFileKeepsOnlyTheMostRecentLines() throws {
        let dir = try directory()
        for index in 0..<(WalkthroughTimingsLog.maximumLines + 5) {
            WalkthroughTimingsLog.record("step-\(index)", milliseconds: 1, enabled: true, in: dir)
        }
        let lines = WalkthroughTimingsLog.lines(in: dir)
        #expect(lines.count == WalkthroughTimingsLog.maximumLines)
        #expect(lines.last?.contains("step-\(WalkthroughTimingsLog.maximumLines + 4)") == true)
        #expect(lines.first?.contains("step-5") == true)
    }

    @Test func theExportIsAFileWithTheSameLines() throws {
        let dir = try directory()
        WalkthroughTimingsLog.record("answer-total", milliseconds: 900.4, enabled: true, in: dir)
        let url = try WalkthroughTimingsLog.exportURL(in: dir)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("answer-total"))
        #expect(text.contains("900.4ms"))
    }

    @Test func clearingRemovesWhatWasRecorded() throws {
        let dir = try directory()
        WalkthroughTimingsLog.record("answer-total", milliseconds: 5, enabled: true, in: dir)
        #expect(!WalkthroughTimingsLog.lines(in: dir).isEmpty)
        WalkthroughTimingsLog.clear(in: dir)
        #expect(WalkthroughTimingsLog.lines(in: dir).isEmpty)
    }
}
