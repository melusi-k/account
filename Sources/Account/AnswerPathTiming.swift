import Foundation
import os
import QuartzCore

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
final class AnswerPathTiming: NSObject {
    static let launchArgument = "-answerPathTiming"
    static let shared = AnswerPathTiming()

    let isEnabled: Bool

    private let log = OSLog(subsystem: "com.melusi.account", category: "answerPath")
    private var openSteps: [String: (start: TimeInterval, signpost: OSSignpostID)] = [:]
    private var finishedSteps: [(name: String, seconds: TimeInterval)] = []
    private var answerStartedAt: TimeInterval?

    // Stall watchdog (issue #197): what the main thread was doing during the block, recorded from a
    // display link rather than a timer, because a repeating timer is run-loop activity of its own
    // and would change what XCUITest counts as idle while it types.
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var stalls: [(at: TimeInterval, seconds: TimeInterval, phase: String)] = []
    private var blocked: TimeInterval = 0
    private var currentPhase = "start"
    private var renders = 0
    private var fieldAppearedCount = 0
    private var fieldDisappearedCount = 0
    private var noteSets = 0
    private var noteMaxLen = 0
    private var ticks = 0
    private var storedNoteLen = 0

    init(isEnabled: Bool = ProcessInfo.processInfo.arguments.contains(AnswerPathTiming.launchArgument)) {
        self.isEnabled = isEnabled
        super.init()
    }

    /// An answer is about to be recorded: the report starts again from here.
    func beginAnswer() {
        guard isEnabled else { return }
        openSteps.removeAll()
        finishedSteps.removeAll()
        stalls.removeAll()
        blocked = 0
        renders = 0
        fieldAppearedCount = 0
        fieldDisappearedCount = 0
        noteSets = 0
        noteMaxLen = 0
        ticks = 0
        storedNoteLen = 0
        currentPhase = "start"
        answerStartedAt = ProcessInfo.processInfo.systemUptime
        startWatchingStalls()
    }

    /// Coarse markers, so a stall can be attributed to the phase the app was in when it began.
    func mark(_ phase: String) {
        guard isEnabled else { return }
        currentPhase = phase
    }

    /// Called first thing in the walkthrough's body: how many times the page was rebuilt.
    func noteRender() {
        guard isEnabled else { return }
        renders += 1
    }

    func fieldAppeared() {
        guard isEnabled else { return }
        fieldAppearedCount += 1
    }

    func fieldDisappeared() {
        guard isEnabled else { return }
        fieldDisappearedCount += 1
    }

    /// The note's length at the moment the answer is saved, so a short note can be told apart from
    /// a note the field never received.
    func noteStored(length: Int) {
        guard isEnabled else { return }
        storedNoteLen = length
    }

    /// Every set the note field receives, with the length it arrived carrying.
    func noteSet(length: Int) {
        guard isEnabled else { return }
        noteSets += 1
        noteMaxLen = Swift.max(noteMaxLen, length)
    }

    private func startWatchingStalls() {
        stopWatchingStalls()
        let link = CADisplayLink(target: self, selector: #selector(displayLinkTicked(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTick = CACurrentMediaTime()
    }

    private func stopWatchingStalls() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Runs on the main thread. A gap longer than a quarter second is a stall: record when it
    /// started, how long it lasted, and the phase marked at the tick before it.
    @objc private func displayLinkTicked(_ link: CADisplayLink) {
        ticks += 1
        let timestamp = link.timestamp
        let gap = timestamp - lastTick
        lastTick = timestamp
        if gap > 0.25, stalls.count < 10, let started = answerStartedAt {
            let at = Swift.max(0, ProcessInfo.processInfo.systemUptime - gap - started)
            stalls.append((at: at, seconds: gap, phase: currentPhase))
            blocked += gap
        }
        if let started = answerStartedAt, ProcessInfo.processInfo.systemUptime - started > 30 {
            stopWatchingStalls()
        }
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
        // The first read is the report the test prints, so the watchdog stops here.
        stopWatchingStalls()
        let steps = finishedSteps.map { step in
            String(format: "%@=%.2fs", step.name, step.seconds)
        }
        let elapsed = answerStartedAt.map {
            String(format: "%.2f", ProcessInfo.processInfo.systemUptime - $0)
        } ?? "-"
        let worst = stalls.max { $0.seconds < $1.seconds }
        let stall = worst.map {
            String(format: "[at +%.2fs for %.2fs in %@]", $0.at, $0.seconds, $0.phase)
        } ?? "[-]"
        return "answerPath elapsed=\(elapsed)s stalls=\(stalls.count) blocked=\(String(format: "%.2f", blocked))s \(stall) renders=\(renders) fieldAppeared=\(fieldAppearedCount) noteSets=\(noteSets) noteMaxLen=\(noteMaxLen) ticks=\(ticks) storedNoteLen=\(storedNoteLen) " + steps.joined(separator: " ")
    }
}
