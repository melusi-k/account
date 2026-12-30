import Foundation
import WatchConnectivity

/// iPhone side of the Watch companion (BL-13): pushes the shared snapshot to the paired Watch
/// when one is there, and answers the Watch's refresh request. Everything is best effort; the
/// app never depends on the session.
@MainActor
final class WatchSnapshotSender: NSObject {
    static let shared = WatchSnapshotSender()

    /// Set by the app so a Watch refresh request can rebuild the snapshot from live data.
    var refreshHandler: (() -> Void)?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    func activate() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    /// #386: tells the Watch the app could not build a snapshot, so it can say so rather than
    /// leaving the last one on screen as if the refresh had worked.
    ///
    /// Same two channels as a snapshot, because the Watch listens on both and either one may be the
    /// only one that arrives.
    func sendUnavailable(reason: String) {
        guard let session, session.activationState == .activated else { return }
        let payload: [String: Any] = ["snapshotUnavailable": reason]
        session.transferUserInfo(payload)
        try? session.updateApplicationContext(payload)
    }

    func send(_ snapshot: SharedAccountSnapshot) {
        guard let session, session.activationState == .activated, session.isPaired,
              session.isWatchAppInstalled,
              let data = try? JSONEncoder.snapshot.encode(snapshot)
        else { return }
        // transferUserInfo queues while unreachable; application context collapses to the
        // latest, which is all a names-and-status snapshot needs.
        session.transferUserInfo(["snapshot": data])
        try? session.updateApplicationContext(["snapshot": data])
    }
}

extension WatchSnapshotSender: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {}

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard message["request"] as? String == "snapshot" else { return }
        Task { @MainActor in
            self.refreshHandler?()
        }
    }
}
