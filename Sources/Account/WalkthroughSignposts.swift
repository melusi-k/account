import Foundation
import os

/// #197: signposts for the walkthrough's answer path and the two things it sets off — the snapshot
/// publish and the live-activity push. The issue says the cause has to be measured rather than
/// guessed at, and a unit test could not reproduce the size the stall happened at, so these exist to
/// be read from one device run instead.
///
/// Off by default: a normal run writes no signposts at all. A diagnostic run turns them on with the
/// launch argument `-walkthroughSignpostsEnabled YES`, which is a UserDefaults value, so nothing in
/// the app has to know about a diagnostic mode.
enum WalkthroughSignposts {
    static let defaultsKey = "walkthroughSignpostsEnabled"

    /// The measured steps, named once so the instrumentation, the screen and the tests cannot
    /// drift apart. Every one of these is what #197 asks a device run to produce.
    enum Step {
        static let answerTotal: StaticString = "answer-total"
        static let answerWrite: StaticString = "answer-write"
        static let answerReread: StaticString = "answer-reread"
        static let answerPending: StaticString = "answer-pending"
        /// The first publish in a process, named apart from the rest because it is the one a person
        /// feels: it pays for the store's first read and the shared container's first write.
        static let snapshotPublishFirst: StaticString = "snapshot-publish-first"
        static let snapshotPublish: StaticString = "snapshot-publish"
        static let liveActivitySync: StaticString = "live-activity-sync"
        /// The walkthrough's own reload of the entry list, which is the one part of the screen's work
        /// after an answer that nothing measured: it re-reads the entries and then runs the latest
        /// completed lookup and the answer comparison, which is a store query over the period.
        static let reloadEntries: StaticString = "reload-entries"

        static let all: [StaticString] = [
            answerTotal,
            answerWrite,
            answerReread,
            answerPending,
            snapshotPublishFirst,
            snapshotPublish,
            liveActivitySync,
            reloadEntries
        ]
    }

    /// Moments that are not measurements but explain the file: when logging was turned on or off,
    /// and when a restore ran. A file that opens with its markers can be read without guessing what
    /// happened before the first timing.
    enum Marker {
        static let loggingEnabled = "logging-enabled"
        static let loggingDisabled = "logging-disabled"
        static let restore = "restore"
        /// #197: a gap on the main actor long enough to be the app holding it, written by
        /// `MainThreadStallProbe` so a focus loss can be read against what the actor was doing.
        static let mainThreadStall = "main-thread-stall"
        /// #197: the note field's focus, so the file says when it was gained and lost rather than
        /// only that typing failed afterwards.
        static let noteFocusGained = "note-focus-gained"
        static let noteFocusLost = "note-focus-lost"
        /// Whether a reload put focus back, which is the difference between a field that was rebuilt
        /// and a field that was never focused in the first place.
        static let noteFocusRestored = "note-focus-restored"
        static let noteFocusNotRestored = "note-focus-not-restored"

        static let all: [String] = [
            loggingEnabled,
            loggingDisabled,
            restore,
            mainThreadStall,
            noteFocusGained,
            noteFocusLost,
            noteFocusRestored,
            noteFocusNotRestored
        ]
    }

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    private static let signposter = OSSignposter(
        subsystem: "com.melusi.account",
        category: "walkthrough"
    )

    /// One measured step. When the flag is off this does nothing, so a caller never needs a branch of
    /// its own and the ordinary path stays exactly what it was.
    struct Interval {
        private let name: StaticString
        private let state: OSSignpostIntervalState?
        private let started: ContinuousClock.Instant?
        private let enabled: Bool

        init(_ name: StaticString, enabled: Bool) {
            self.name = name
            self.enabled = enabled
            guard enabled else {
                state = nil
                started = nil
                return
            }
            state = WalkthroughSignposts.signposter.beginInterval(name)
            started = ContinuousClock.now
        }

        /// Ends the interval and, when the diagnostic flag is on, also records the timing in the
        /// file the Diagnostics screen can hand out. A person with only a phone cannot read the
        /// system log, so the same measurement has to exist somewhere they can reach.
        func end() {
            guard let state, let started else { return }
            WalkthroughSignposts.signposter.endInterval(name, state)
            let elapsed = ContinuousClock.now - started
            let parts = elapsed.components
            let milliseconds = Double(parts.seconds) * 1000
                + Double(parts.attoseconds) / 1_000_000_000_000_000
            WalkthroughTimingsLog.record(String(describing: name), milliseconds: milliseconds, enabled: enabled)
        }
    }

    static func begin(_ name: StaticString) -> Interval {
        Interval(name, enabled: isEnabled())
    }

    /// Whether the process's first publish has already been written to the timings file.
    @MainActor private static var firstPublishFlushed = false

    /// #197: writes the process's first publish to the timings file.
    ///
    /// The first publish happens at launch, before anyone has turned logging on, so measuring it at
    /// the time would record nothing. Its number is therefore kept by `SharedSnapshotPublisher` and
    /// written here when logging is turned on: the line says what the first publish in this process
    /// cost, which is the stall the issue is about, and the warm publishes that follow are recorded
    /// by the ordinary step. Written once per process.
    @MainActor
    static func flushFirstPublishIfNeeded(
        milliseconds: Double? = nil,
        enabled: Bool = isEnabled(),
        in directory: URL? = nil
    ) {
        guard !firstPublishFlushed else { return }
        guard let milliseconds = milliseconds ?? SharedSnapshotPublisher.firstPublishMilliseconds else { return }
        WalkthroughTimingsLog.record(
            String(describing: Step.snapshotPublishFirst),
            milliseconds: milliseconds,
            enabled: enabled,
            in: directory
        )
        // Only counts as flushed when something was actually written, so a flush attempted while
        // logging is off does not swallow the number.
        if enabled { firstPublishFlushed = true }
    }

    /// Measures one step that may throw. The interval closes on both paths, so a failed write cannot
    /// leave an interval open and make the next reading meaningless.
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let interval = begin(name)
        defer { interval.end() }
        return try body()
    }
}
