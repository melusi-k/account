import SwiftData
import SwiftUI

@main
struct AccountApp: App {
    @State private var containerResult: Result<ModelContainer, Error>

    init() {
        _containerResult = State(initialValue: Self.makeContainer())
    }

    private static func makeContainer() -> Result<ModelContainer, Error> {
        do {
            return .success(try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                migrationPlan: AccountMigrationPlan.self
            ))
        } catch {
            return .failure(error)
        }
    }

    var body: some Scene {
        WindowGroup {
            switch containerResult {
            case .success(let container):
                ContentView()
                    .modelContainer(container)
            case .failure(let error):
                DataStoreRecoveryView(message: error.localizedDescription) {
                    containerResult = Self.makeContainer()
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
