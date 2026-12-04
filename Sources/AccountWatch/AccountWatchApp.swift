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
        if let context = session.receivedApplicationContext["snapshot"] as? Data {
            accept(context)
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        isReachable = session.isReachable
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let data = userInfo["snapshot"] as? Data { accept(data) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let data = applicationContext["snapshot"] as? Data { accept(data) }
    }

    private func accept(_ data: Data) {
        guard let decoded = try? JSONDecoder.snapshot.decode(SharedAccountSnapshot.self, from: data) else { return }
        snapshot = decoded
        receivedAt = .now
        cache(data)
    }

    // MARK: On-watch cache

    private static var cacheURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("account-watch-snapshot.json")
    }

    private func loadCached() {
        guard let url = Self.cacheURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder.snapshot.decode(SharedAccountSnapshot.self, from: data)
        else { return }
        snapshot = decoded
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
