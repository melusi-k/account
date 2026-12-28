import SwiftData
import SwiftUI
import UIKit

@main
struct AccountApp: App {
    @State private var opener: DataStoreOpener
    /// Used to sweep the Share Extension's inbox every time the app comes back to the foreground.
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // A UI-test launch may name its own store. Debug builds only: a release binary that can be
        // pointed at a different store file is a release binary that can open the wrong file, and the
        // argument exists only to make tests independent of each other.
        if let name = UserDefaults.standard.string(forKey: "uiTestStoreName"),
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Self.removePreviousUITestStore(keeping: name)
        }
        // A UI-test launch may start with nothing recorded in the walkthrough timings. Debug builds
        // only, for the same reason as the store above: the file is diagnostic output, and a shipping
        // binary that can be told to delete it is a binary that can be told to delete something that
        // is not its own. The walkthrough timings test asserts the screen's empty state, and that
        // state has to be produced rather than inherited from whatever ran before it.
        if ProcessInfo.processInfo.arguments.contains("-uiTestClearWalkthroughTimings") {
            WalkthroughTimingsLog.clear()
        }
        #endif
        _opener = State(initialValue: DataStoreOpener(open: Self.makeContainer))
        // Watch companion: answer refresh requests by republishing the shared snapshot.
        WatchSnapshotSender.shared.refreshHandler = {
            guard let container = try? ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self
            ) else { return }
            let defaults = UserDefaults.standard
            let day = defaults.object(forKey: "accountingDay") as? Int ?? 1
            SharedSnapshotPublisher.publish(in: container.mainContext, accountingDay: day)
        }
        WatchSnapshotSender.shared.activate()
        // #398: a file shared into the App Group that no import is using does not survive a launch.
        SharedEvidenceInboxSweeper.sweep()
    }

    /// The store a UI-test launch should use, when one is named.
    ///
    /// A per-test store is what makes the tests independent: with one shared store, a test can only
    /// be as clean as the last process's exit, and a store deleted at launch races a previous
    /// process that is still finishing its writes. A named store removes the shared thing rather
    /// than waiting for the race to go the right way.
    private static var uiTestStoreURL: URL? {
        #if DEBUG
        guard let name = UserDefaults.standard.string(forKey: "uiTestStoreName"),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let safe = name.replacingOccurrences(of: "/", with: "-")
        return URL.applicationSupportDirectory.appending(path: "\(safe).store")
        #else
        // Release builds always open the app's own store, whatever they are launched with.
        return nil
        #endif
    }

    /// Removes the store the previous UI-test launch used.
    ///
    /// A named store is unique per launch, so nothing is shared and nothing has to be deleted for a
    /// test to start clean; what is left behind is one file per launch, which is harmless on CI and
    /// clutter on a developer machine. Deleting the previous name on the next launch keeps exactly
    /// one of them around, and only ever a store this flag created.
    ///
    /// Called once from `init`, before the opener exists.
    #if DEBUG
    private static func removePreviousUITestStore(keeping name: String) {
        let defaults = UserDefaults.standard
        guard let previous = defaults.string(forKey: "uiTestPreviousStoreName"), previous != name else {
            defaults.set(name, forKey: "uiTestPreviousStoreName")
            return
        }
        let safe = previous.replacingOccurrences(of: "/", with: "-")
        let url = URL.applicationSupportDirectory.appending(path: "\(safe).store")
        for suffix in ["", "-shm", "-wal"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path() + suffix))
        }
        defaults.set(name, forKey: "uiTestPreviousStoreName")
    }
    #endif

    private static func makeContainer() -> Result<ModelContainer, Error> {
        do {
            let schema = Schema(versionedSchema: AccountCurrentSchema.self)
            // #383: the store holds every name and amount, so it is born inside a protected
            // directory and its files are protected as soon as they exist.
            DataProtection.protectApplicationSupport()
            let container: ModelContainer
            if let url = uiTestStoreURL {
                container = try ModelContainer(
                    for: schema,
                    migrationPlan: AccountMigrationPlan.self,
                    configurations: ModelConfiguration(url: url)
                )
            } else {
                container = try ModelContainer(
                    for: schema,
                    migrationPlan: AccountMigrationPlan.self
                )
            }
            DataProtection.protectStoreFiles()
            return .success(container)
        } catch {
            // The recovery screen shows this, and the log keeps it after the app is gone.
            StoreDiagnostics.report(openFailure: error)
            return .failure(error)
        }
    }

    var body: some Scene {
        WindowGroup {
            switch opener.result {
            case .success(let container):
                ContentView()
                    .modelContainer(container)
                    // #197: when the diagnostic flag is already on at launch, the stall probe starts
                    // with the app rather than waiting for the switch to be touched again.
                    .task { MainThreadStallProbe.startIfEnabled() }
            case .failure(let error):
                DataStoreRecoveryView(error: error) {
                    opener.retry()
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // #398: the same rule on returning to the foreground, so a share that arrived while the
            // app was suspended does not sit there for a whole session.
            if phase == .active {
                SharedEvidenceInboxSweeper.sweep()
            }
            // #197: the probe measures time the main actor was unavailable, and a suspended app is
            // not that. A tick that could not be resumed while the app was in the background would
            // otherwise be recorded as a stall as long as the suspension, which would be the loudest
            // line in the log and would mean nothing. Stopped on leaving the foreground and started
            // again with a fresh baseline on return, so the log only ever holds foreground time.
            if phase == .active {
                MainThreadStallProbe.startIfEnabled()
            } else {
                MainThreadStallProbe.stop()
            }
        }
    }
}

/// Launch recovery state: if the data store cannot be opened, the app stays alive and
/// offers a retry instead of crashing (Stage 2 recovery states). Nothing is deleted or
/// reset; retrying re-attempts the same store.
///
/// A store that will not open is the failure the user cannot work around, so the screen carries the
/// evidence as well as the retry: the real error, the files on disk, the version the app expects and
/// the hashes the store recorded, all copyable, plus an export of the store with its sidecars.
struct DataStoreRecoveryView: View {
    let error: Error
    let retry: () -> Void

    @State private var diagnostics: String
    @State private var exportedArchive: URL?
    @State private var exportError: String?
    @State private var isSharing = false

    init(error: Error, retry: @escaping () -> Void) {
        self.error = error
        self.retry = retry
        _diagnostics = State(initialValue: StoreDiagnostics.report(openFailure: error))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Account data could not be opened", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text("Nothing was deleted or changed. Try opening the store again.")
                Text(diagnostics)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Try again", action: retry)
                    .buttonStyle(.borderedProminent)
                Button("Copy diagnostics") {
                    UIPasteboard.general.string = diagnostics
                }
                Button(exportedArchive == nil ? "Export store for support" : "Share exported store") {
                    if let archive = exportedArchive {
                        isSharing = true
                    } else {
                        do {
                            exportedArchive = try StoreDiagnostics.exportStore()
                            isSharing = true
                        } catch {
                            exportError = String(describing: error)
                        }
                    }
                }
                if let exportError {
                    Text("The store could not be exported: \(exportError)")
                        .font(.footnote)
                }
            }
            .padding()
        }
        .sheet(isPresented: $isSharing) {
            if let exportedArchive {
                ShareSheet(items: [exportedArchive])
            }
        }
    }
}

/// The system share sheet, so an exported store can leave the phone.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
