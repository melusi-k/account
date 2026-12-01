import SwiftData
import SwiftUI

@main
struct AccountApp: App {
    private let modelContainer: ModelContainer = {
        do {
            return try ModelContainer(
                for: Schema(versionedSchema: AccountSchemaV1.self),
                migrationPlan: AccountMigrationPlan.self
            )
        } catch {
            fatalError("Unable to create the account data store: \\(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(modelContainer)
    }
}
