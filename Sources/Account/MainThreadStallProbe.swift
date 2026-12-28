import Foundation

/// #197: what the main actor was doing while a person typed.
///
/// The answer path is measured step by step, but the fault this exists for happens in the note field:
/// a character lands and then the field stops accepting input. Whether that is the app holding the
/// main actor or the simulator taking focus away can only be told apart by knowing whether the actor
/// was busy at that moment, so this ticks on the main actor and records every gap longer than the
/// threshold.
///
/// A late tick is not the tick's fault. The task sleeps off the actor and can only be resumed when
/// the actor is free again, so the gap between two ticks is the time the actor was unavailable.
///
/// Off unless the diagnostic flag is on, like every other part of the timings file, and inert twice
/// over: a caller never has to know whether it is already running.
///
/// It measures foreground time only. A suspended app cannot resume a tick, so the gap across a
/// suspension would be recorded as a stall as long as the suspension and would mean nothing; the app
/// stops the probe when the scene leaves the foreground and starts it again on return.
///
/// It does not write every gap it sees. A starved simulator hiccups constantly, and a file with a
/// line per hiccup buries the measured steps it is meant to sit beside: the first version of this
/// filled the file's 400-line budget during one run, and the answer's own steps fell out of it. So a
/// gap is held in memory, only a gap long enough to be the actor genuinely held is written on its
/// own, and the gaps before a focus loss are written beside that loss, which is the moment they are
/// there to explain.
@MainActor
enum MainThreadStallProbe {
    /// A gap this long is the actor being unavailable, not a tick arriving late by a hair.
    static let thresholdMilliseconds: Double = 150
    /// A gap this long is the actor held rather than a hiccup, and is written to the file on its own.
    static let recordThresholdMilliseconds: Double = 1000
    /// How often the probe asks to be resumed: short enough that a stall is measured from its start.
    static let tickMilliseconds: UInt64 = 50
    /// How many gaps are kept in memory to answer "what was the actor doing just before this?".
    static let recentLimit = 8
    /// How far back a focus loss looks for the gap that explains it.
    static let recentWindowMilliseconds: Double = 3000

    /// One gap the actor left between ticks.
    struct Stall: Equatable {
        let milliseconds: Double
        let at: Date
    }

    /// The gaps not yet written, oldest first, at most `recentLimit` of them.
    private(set) static var recentStalls: [Stall] = []

    private static var task: Task<Void, Never>?

    static var isRunning: Bool { task != nil }

    /// Starts the probe when the diagnostic flag is on, and does nothing at all otherwise.
    static func startIfEnabled(enabled: Bool = WalkthroughSignposts.isEnabled()) {
        guard enabled, task == nil else { return }
        task = Task { @MainActor in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: tickMilliseconds * 1_000_000)
                let now = ContinuousClock.now
                let gap = milliseconds(from: last, to: now)
                note(gapMilliseconds: gap)
                last = now
            }
        }
    }

    static func stop() {
        task?.cancel()
        task = nil
        // A gap held from before a suspension says nothing about what happens after it.
        recentStalls.removeAll()
    }

    /// Takes one measured gap. Held in memory unless it is long enough to be the actor held, in
    /// which case it is written where it happened.
    static func note(
        gapMilliseconds: Double,
        at date: Date = .now,
        enabled: Bool = WalkthroughSignposts.isEnabled(),
        in directory: URL? = nil
    ) {
        guard gapMilliseconds > thresholdMilliseconds else { return }
        recentStalls.append(Stall(milliseconds: gapMilliseconds, at: date))
        if recentStalls.count > recentLimit {
            recentStalls.removeFirst(recentStalls.count - recentLimit)
        }
        guard gapMilliseconds >= recordThresholdMilliseconds else { return }
        WalkthroughTimingsLog.record(
            WalkthroughSignposts.Marker.mainThreadStall,
            milliseconds: gapMilliseconds,
            enabled: enabled,
            in: directory,
            now: date
        )
    }

    /// Writes the one gap that best explains what just happened, and forgets what it read.
    ///
    /// Called at the moment a focus loss is recorded, so the file reads as cause then event instead
    /// of as a page of hiccups. One line at most: a focus loss is not a reason to write a list.
    @discardableResult
    static func recordWorstRecentStall(
        before date: Date = .now,
        enabled: Bool = WalkthroughSignposts.isEnabled(),
        in directory: URL? = nil
    ) -> Double? {
        let window = recentStalls.filter {
            date.timeIntervalSince($0.at) * 1000 <= recentWindowMilliseconds
        }
        recentStalls.removeAll()
        guard let worst = window.max(by: { $0.milliseconds < $1.milliseconds }) else { return nil }
        WalkthroughTimingsLog.record(
            WalkthroughSignposts.Marker.mainThreadStall,
            milliseconds: worst.milliseconds,
            enabled: enabled,
            in: directory,
            now: date
        )
        return worst.milliseconds
    }

    /// Forgets the gaps held in memory. Tests use it so one case cannot read another's.
    static func resetRecentStalls() {
        recentStalls.removeAll()
    }

    /// The probe's own arithmetic, apart from the ticking so the measurement can be tested without
    /// waiting for a real stall.
    static func milliseconds(
        from start: ContinuousClock.Instant,
        to end: ContinuousClock.Instant
    ) -> Double {
        let parts = end - start
        return Double(parts.components.seconds) * 1000
            + Double(parts.components.attoseconds) / 1_000_000_000_000_000
    }
}
