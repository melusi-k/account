import SwiftData
import SwiftUI

@main
struct AccountApp: App {
    @State private var opener: DataStoreOpener

    init() {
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

    private static func makeContainer() -> Result<ModelContainer, Error> {
        do {
            return .success(try ModelContainer(
                for: Schema(versionedSchema: AccountCurrentSchema.self),
                migrationPlan: AccountMigrationPlan.self
            ))
        } catch {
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
                DataStoreRecoveryView(message: error.localizedDescription) {
                    opener.retry()
                }
            }
        }
    }
}

/// Launch recovery state: if the data store cannot be opened, the app stays alive and
/// offers a retry instead of crashing (Stage 2 recovery states). Nothing is deleted or
/// reset; retrying re-attempts the same store.
struct DataStoreRecoveryView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Account data could not be opened", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Nothing was deleted or changed. Try opening the store again. (\(message))")
        } actions: {
            Button("Try again", action: retry)
        }
    }
}

