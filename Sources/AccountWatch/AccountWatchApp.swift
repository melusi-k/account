import SwiftUI
import WatchConnectivity

/// Apple Watch companion (BL-13): view-only names and status for the current period, plus
/// account progress. Never amounts or notes. The snapshot arrives over WatchConnectivity from
/// the iPhone; anything unavailable or stale is labelled, and the app asks the iPhone for a
/// refresh on open.

@main
struct AccountWatchApp: App {
    @State private var receiver = WatchSnapshotReceiver()

    var body: some Scene {
        WindowGroup {
            WatchHomeView(receiver: receiver)
                .privacySensitive()
        }
    }
}

/// Receives the snapshot pushed from the iPhone and answers nothing back. The last snapshot is
/// kept on the watch so reopening is instant and honestly labelled when old.
@Observable
final class WatchSnapshotReceiver: NSObject, WCSessionDelegate {
    private(set) var snapshot: SharedAccountSnapshot?
    /// Why the last snapshot could not be read, if it could not. Kept apart from `snapshot` so a
    /// failed read is never shown as "no account yet" (#393).
    private(set) var loadFailure: String?
    private(set) var receivedAt: Date?
    private(set) var isReachable = false

    override init() {
        super.init()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
        loadCached()
    }

    var isStale: Bool {
        guard let snapshot else { return false }
        return SharedSnapshotStore.isStale(snapshot, now: .now)
    }

    /// Asks the iPhone to publish a fresh snapshot (BL-13 refresh request).
    func requestRefresh() {
        guard WCSession.isSupported(), WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["request": "snapshot"], replyHandler: nil)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: (any Error)?) {
        isReachable = session.isReachable
        acceptUnavailable(session.receivedApplicationContext["snapshotUnavailable"] as? String)
        if let context = session.receivedApplicationContext["snapshot"] as? Data {
            accept(context)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        isReachable = session.isReachable
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        acceptUnavailable(userInfo["snapshotUnavailable"] as? String)
        if let data = userInfo["snapshot"] as? Data { accept(data) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        acceptUnavailable(applicationContext["snapshotUnavailable"] as? String)
        if let data = applicationContext["snapshot"] as? Data { accept(data) }
    }

    /// #386: the iPhone answered a refresh by saying it could not read the store. That is a state
    /// the Watch shows, not a message it drops: without this the last snapshot stayed on screen with
    /// nothing to say the refresh had failed.
    private func acceptUnavailable(_ reason: String?) {
        guard let reason else { return }
        loadFailure = reason
    }

    private func accept(_ data: Data) {
        switch StoreRead.load({ try JSONDecoder.snapshot.decode(SharedAccountSnapshot.self, from: data) }) {
        case .loaded(let decoded):
            snapshot = decoded
            loadFailure = nil
            receivedAt = .now
            cache(data)
        case .failed(let reason):
            loadFailure = reason
        }
    }

    // MARK: On-watch cache

    private static var cacheURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("account-watch-snapshot.json")
    }

    private func loadCached() {
        guard let url = Self.cacheURL, let data = try? Data(contentsOf: url) else { return }
        switch StoreRead.load({ try JSONDecoder.snapshot.decode(SharedAccountSnapshot.self, from: data) }) {
        case .loaded(let decoded):
            snapshot = decoded
        case .failed(let reason):
            loadFailure = reason
        }
    }

    private func cache(_ data: Data) {
        guard let url = Self.cacheURL else { return }
        try? data.write(to: url, options: .atomic)
    }
}

struct WatchHomeView: View {
    let receiver: WatchSnapshotReceiver

    var body: some View {
        NavigationStack {
            Group {
                if let snapshot = receiver.snapshot {
                    List {
                        Section {
                            HStack {
                                Text(snapshot.periodLabel)
                                Spacer()
                                Text(snapshot.progressText)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            if receiver.isStale {
                                Text("Not updated recently")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if receiver.loadFailure != nil {
                                Text("The latest update could not be read")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Section {
                            ForEach(snapshot.entries) { entry in
                                HStack {
                                    Image(systemName: entry.isAnswered ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(entry.isAnswered ? Color.green : Color.secondary)
                                    Text(entry.name)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                } else if let failure = receiver.loadFailure {
                    ContentUnavailableView(
                        "Could not load",
                        systemImage: "exclamationmark.triangle",
                        description: Text(failure)
                    )
                } else {
                    ContentUnavailableView(
                        "No account yet",
                        systemImage: "iphone",
                        description: Text("Open account on your iPhone and the month's names and status appear here.")
                    )
                }
            }
            .navigationTitle("account")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        receiver.requestRefresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!receiver.isReachable)
                }
            }
            .onAppear {
                receiver.requestRefresh()
            }
        }
    }
}
