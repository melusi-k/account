import SwiftData
import SwiftUI
import UIKit

@main
struct AccountApp: App {
    @State private var opener: DataStoreOpener

    init() {
        Self.resetStoreIfUITestAsked()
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
    }

    /// UI tests get a store of their own. The same shape as the AppLock reset flag: a launch
    /// argument, read only here, that deletes the store before it is opened so every test starts
    /// from nothing. Without it a suite is order-dependent and an assertion that a row appeared
    /// passes on a leftover from the previous test, which is a test that proves nothing.
    ///
    /// Called once from `init`, before the opener exists, and not from `makeContainer`: the opener
    /// calls its open closure again on the recovery screen's retry, and a second reset on that path
    /// would delete the store underneath a run that is already going.
    /// The store a UI-test launch should use, when one is named.
    ///
    /// A per-test store is what makes the tests independent: with one shared store, a test can only
    /// be as clean as the last process's exit, and a store deleted at launch races a previous
    /// process that is still finishing its writes. A named store removes the shared thing rather
    /// than waiting for the race to go the right way.
    private static var uiTestStoreURL: URL? {
        guard let name = UserDefaults.standard.string(forKey: "uiTestStoreName"),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let safe = name.replacingOccurrences(of: "/", with: "-")
        return URL.applicationSupportDirectory.appending(path: "\(safe).store")
    }

    private static func resetStoreIfUITestAsked() {
        let asked = UserDefaults.standard.bool(forKey: "uiTestResetStore")
        guard asked else { return }
        let storeURL = uiTestStoreURL ?? StoreDiagnostics.defaultStoreURL
        let manager = FileManager.default
        for suffix in ["", "-shm", "-wal"] {
            try? manager.removeItem(at: URL(fileURLWithPath: storeURL.path() + suffix))
        }
    }

    private static func makeContainer() -> Result<ModelContainer, Error> {
        do {
            let schema = Schema(versionedSchema: AccountCurrentSchema.self)
            if let url = uiTestStoreURL {
                return .success(try ModelContainer(
                    for: schema,
                    migrationPlan: AccountMigrationPlan.self,
                    configurations: ModelConfiguration(url: url)
                ))
            }
            return .success(try ModelContainer(
                for: schema,
                migrationPlan: AccountMigrationPlan.self
            ))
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
            case .failure(let error):
                DataStoreRecoveryView(error: error) {
                    opener.retry()
                }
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
