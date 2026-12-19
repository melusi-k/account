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

        init(_ name: StaticString, enabled: Bool) {
            self.name = name
            guard enabled else {
                state = nil
                return
            }
            state = WalkthroughSignposts.signposter.beginInterval(name)
        }

        func end() {
            guard let state else { return }
            WalkthroughSignposts.signposter.endInterval(name, state)
        }
    }

    static func begin(_ name: StaticString) -> Interval {
        Interval(name, enabled: isEnabled())
    }

    /// Measures one step that may throw. The interval closes on both paths, so a failed write cannot
    /// leave an interval open and make the next reading meaningless.
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let interval = begin(name)
        defer { interval.end() }
        return try body()
    }
}
