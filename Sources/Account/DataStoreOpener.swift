import SwiftData

/// Stage 2 store recovery state, extracted from AccountApp so the retry path is
/// unit-testable (Stage 2 verification work package). The app holds one opener: a
/// failed open keeps the app alive on the recovery screen, and each retry re-runs
/// the same open. A store that opened successfully is never re-opened.
struct DataStoreOpener {
    private let open: () -> Result<ModelContainer, Error>

    /// The latest attempt's outcome. The app renders the store on success and the
    /// recovery screen on failure.
    private(set) var result: Result<ModelContainer, Error>

    init(open: @escaping () -> Result<ModelContainer, Error>) {
        self.open = open
        self.result = open()
    }

    /// Re-attempts the open after a failure. No-op once the store has opened.
    mutating func retry() {
        guard case .failure = result else { return }
        result = open()
    }
}
