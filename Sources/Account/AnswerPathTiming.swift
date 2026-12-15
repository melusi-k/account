import Foundation
import os

/// How long each step of recording a walkthrough answer takes (issue #197).
///
/// The note field loses what is typed into it while the app is busy for around fifteen seconds
/// after an answer. The candidates are the shared snapshot publish and the live-activity sync, and
/// neither has been measured, so this records every step of the answer: one interval per step,
/// emitted as an os_signpost for Instruments and kept as one line of text the app shows, which a UI
/// test reads back. The app's own log cannot be read from a CI job log, and the accessibility tree
/// is the one channel the test has into the app.
///
/// Off unless the app is launched with `-answerPathTiming`: a normal launch pays one boolean.
@MainActor
final class AnswerPathTiming {
    static let launchArgument = "-answerPathTiming"
    static let shared = AnswerPathTiming()

    let isEnabled: Bool

    private let log = OSLog(subsystem: "com.melusi.account", category: "answerPath")
    private var openSteps: [String: (start: TimeInterval, signpost: OSSignpostID)] = [:]
    private var finishedSteps: [(name: String, seconds: TimeInterval)] = []
    private var answerStartedAt: TimeInterval?

    init(isEnabled: Bool = ProcessInfo.processInfo.arguments.contains(AnswerPathTiming.launchArgument)) {
        self.isEnabled = isEnabled
    }

    /// An answer is about to be recorded: the report starts again from here.
    func beginAnswer() {
        guard isEnabled else { return }
        openSteps.removeAll()
        finishedSteps.removeAll()
        answerStartedAt = ProcessInfo.processInfo.systemUptime
    }

    /// Runs `work`, recording how long it took under `step`. Work that throws still closes its step,
    /// so a failed save is measured rather than left open.
    func measure<T>(_ step: String, _ work: () throws -> T) rethrows -> T {
        guard isEnabled, answerStartedAt != nil else { return try work() }
        let signpost = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: "answerStep", signpostID: signpost, "%{public}@", step)
        openSteps[step] = (ProcessInfo.processInfo.systemUptime, signpost)
        defer {
            if let open = openSteps.removeValue(forKey: step) {
                finishedSteps.append((step, ProcessInfo.processInfo.systemUptime - open.start))
                os_signpost(.end, log: log, name: "answerStep", signpostID: open.signpost)
            }
        }
        return try work()
    }

    /// The last answer's steps, in the order they finished, and the time since it began.
    var report: String {
        guard isEnabled else { return "" }
        let steps = finishedSteps.map { step in
            String(format: "%@=%.2fs", step.name, step.seconds)
        }
        let elapsed = answerStartedAt.map {
            String(format: "%.2f", ProcessInfo.processInfo.systemUptime - $0)
        } ?? "-"
        return "answerPath elapsed=\(elapsed)s " + steps.joined(separator: " ")
    }
}
