import Foundation
import os

/// What keeps the shared inbox from becoming a holding area nobody can see (#398).
///
/// The extension writes into the App Group; only the app can take a file out. Until the destination
/// step exists, a file that arrives is attached to nothing, so it must not survive the next launch:
/// the app's own rule for imports is that it never keeps a copy of a statement, and an inbox nobody
/// drains would break that rule quietly.
///
/// So the inbox is swept at launch and every time the app becomes active. A file an import is using
/// at that moment is kept; everything else goes. What is logged is the count, never the names.
@MainActor
enum SharedEvidenceInboxSweeper {
    private static let logger = Logger(subsystem: "com.melusi.account", category: "SharedEvidence")

    /// Sweeps once, and says how many files it discarded.
    @discardableResult
    static func sweep(inbox: SharedEvidenceInbox = SharedEvidenceInbox()) -> Int {
        let removed = (try? inbox.sweep(keeping: SharedEvidenceInFlight.shared.current)) ?? 0
        if removed > 0 {
            logger.info("Discarded \(removed, privacy: .public) shared evidence file(s) that were never attached.")
        }
        return removed
    }
}

/// The shared files an import is using right now.
///
/// In memory on purpose: an import cannot outlive the process, so a relaunch never resumes one, and
/// anything still in the inbox after a relaunch is by definition unattached.
@MainActor
final class SharedEvidenceInFlight {
    static let shared = SharedEvidenceInFlight()

    private var identifiers: Set<String> = []

    /// Marks a file as being imported, so a sweep that runs meanwhile leaves it alone.
    func begin(_ file: SharedEvidenceFile) {
        identifiers.insert(file.id)
    }

    /// Marks the import as finished, whether it attached the file or not.
    func end(_ file: SharedEvidenceFile) {
        identifiers.remove(file.id)
    }

    /// What a sweep must keep.
    var current: Set<String> { identifiers }
}
