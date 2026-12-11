import Foundation

/// The two moments the app publishes the widget and Watch snapshot: when the root view appears, and
/// when the app becomes active again. A separate type so the wiring itself is testable — the fault
/// this covers was the wiring, not the publisher, and a test that calls the publisher directly stays
/// green when the view stops calling it.
@MainActor
struct SharedSnapshotRefresher {
    private let publish: @MainActor () -> Void

    init(publish: @escaping @MainActor () -> Void) {
        self.publish = publish
    }

    /// The app has appeared: publish before the user touches anything.
    func onAppear() {
        publish()
    }

    /// The app has come back to the foreground: publish, so a period that changed while the app was
    /// in the background is not shown from a stale file.
    func onActive() {
        publish()
    }
}
