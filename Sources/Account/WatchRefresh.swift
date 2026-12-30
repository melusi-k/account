import Foundation
import SwiftData

/// #386: what a Watch refresh request does with the app's store, and what it says when there is
/// no store to read.
///
/// The handler used to open a second `ModelContainer` of its own with `try?` and return when that
/// failed. A refresh that could not reach the store therefore did nothing at all: the Watch asked,
/// nobody answered, and the last snapshot stayed on screen as if the request had worked. The app
/// already builds one container and knows whether it opened, so this reads that outcome instead of
/// building another, and reports the failure to the Watch rather than swallowing it.
///
/// Kept apart from `AccountApp` so a test can drive the publish and the unavailable paths without a
/// Watch session or a real store.
@MainActor
enum WatchRefresh {
    static func run(
        container: ModelContainer?,
        failure: String?,
        publish: (ModelContainer) -> Void,
        reportUnavailable: (String) -> Void
    ) {
        if let container {
            publish(container)
            return
        }
        reportUnavailable(failure ?? String(localized: "The app's store is not open yet."))
    }
}
