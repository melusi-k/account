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
@MainActor
enum MainThreadStallProbe {
    /// A gap this long is the actor being unavailable, not a tick arriving late by a hair.
    static let thresholdMilliseconds: Double = 150
    /// How often the probe asks to be resumed: short enough that a stall is measured from its start.
    static let tickMilliseconds: UInt64 = 50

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
                if gap > thresholdMilliseconds {
                    WalkthroughTimingsLog.record(
                        WalkthroughSignposts.Marker.mainThreadStall,
                        milliseconds: gap
                    )
                }
                last = now
            }
        }
    }

    static func stop() {
        task?.cancel()
        task = nil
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
