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
final class AnswerPathTiming: NSObject {
    static let launchArgument = "-answerPathTiming"
    static let shared = AnswerPathTiming()

    let isEnabled: Bool

    private let log = OSLog(subsystem: "com.melusi.account", category: "answerPath")
    private var openSteps: [String: (start: TimeInterval, signpost: OSSignpostID)] = [:]
    private var finishedSteps: [(name: String, seconds: TimeInterval)] = []
    private var answerStartedAt: TimeInterval?

    // Heartbeat (issue #197): a timer on a utility queue sends a beat every 50ms, then hops to the
    // main queue and records how long that hop took. The latency is the main thread's unavailability
    // measured from outside it, so it does not depend on the main thread being free to tick. A
    // CADisplayLink was tried first and never fired under the UI test (ticks=0), which made
    // stalls=0 meaningless; this one counts its own beats so a missing sample is visible.
    private var heartbeat: DispatchSourceTimer?
    private let beat = HeartbeatBox()
    private var stalls: [(at: TimeInterval, seconds: TimeInterval, phase: String)] = []
    private var blocked: TimeInterval = 0
    private var currentPhase = "start"
    private var renders = 0
    private var fieldAppearedCount = 0
    private var fieldDisappearedCount = 0
    private var noteSets = 0
    private var noteMaxLen = 0
    private var ticks = 0
    private var storedNoteSample: String?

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
        storedNoteSample = nil
        currentPhase = "start"
        answerStartedAt = ProcessInfo.processInfo.systemUptime
        startHeartbeat()
    }

    /// Coarse markers, so a stall can be attributed to the phase the app was in when it began.
    func mark(_ phase: String) {
        guard isEnabled else { return }
        currentPhase = phase
        beat.set(phase: phase)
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
        guard isEnabled, storedNoteSample == nil, let started = answerStartedAt else { return }
        storedNoteSample = String(
            format: "storedNoteLen=%d at +%.2fs",
            length,
            ProcessInfo.processInfo.systemUptime - started
        )
    }

    /// Every set the note field receives, with the length it arrived carrying.
    func noteSet(length: Int) {
        guard isEnabled else { return }
        noteSets += 1
        noteMaxLen = Swift.max(noteMaxLen, length)
    }

    private func startHeartbeat() {
        stopHeartbeat()
        beat.start(phase: currentPhase)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50))
        timer.setEventHandler { [beat] in
            guard beat.isRunning else { return }
            let sentAt = ProcessInfo.processInfo.systemUptime
            let phase = beat.phase
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    AnswerPathTiming.shared.recordBeat(sentAt: sentAt, phase: phase)
                }
            }
        }
        timer.resume()
        heartbeat = timer
    }

    private func stopHeartbeat() {
        heartbeat?.cancel()
        heartbeat = nil
        beat.stop()
    }

    /// Called on the main queue once the beat that was sent at `sentAt` arrives. The wait between
    /// the two is how long the main thread was unavailable.
    func recordBeat(sentAt: TimeInterval, phase: String) {
        guard isEnabled else { return }
        ticks += 1
        let latency = ProcessInfo.processInfo.systemUptime - sentAt
        if latency > 0.25, stalls.count < 10 {
            let at = Swift.max(0, sentAt - (answerStartedAt ?? sentAt))
            stalls.append((at: at, seconds: latency, phase: phase))
            blocked += latency
        }
        if let started = answerStartedAt, ProcessInfo.processInfo.systemUptime - started > 30 {
            stopHeartbeat()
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
        // The view body reads this on every render, and the first render comes immediately after
        // the answer, so stopping the heartbeat on the first read killed it before its first beat
        // (ticks=0 on three runs). The 30 second window bounds it instead.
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
        return "answerPath elapsed=\(elapsed)s stalls=\(stalls.count) blocked=\(String(format: "%.2f", blocked))s \(stall) renders=\(renders) fieldAppeared=\(fieldAppearedCount) noteSets=\(noteSets) noteMaxLen=\(noteMaxLen) ticks=\(ticks) \(storedNoteSample ?? "storedNoteLen=none") " + steps.joined(separator: " ")
    }
}

/// The state the heartbeat's sending queue shares with the main actor: which phase the app is in,
/// and whether beats are still wanted. Locked, because it is read on a utility queue and written on
/// the main thread.
private final class HeartbeatBox: @unchecked Sendable {
    private let lock = NSLock()
    private var phaseValue = "start"
    private var running = false

    var phase: String {
        lock.lock()
        defer { lock.unlock() }
        return phaseValue
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    func set(phase: String) {
        lock.lock()
        phaseValue = phase
        lock.unlock()
    }

    func start(phase: String) {
        lock.lock()
        phaseValue = phase
        running = true
        lock.unlock()
    }

    func stop() {
        lock.lock()
        running = false
        lock.unlock()
    }
}
