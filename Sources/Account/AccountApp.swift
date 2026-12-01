import SwiftData
import SwiftUI

@main
struct AccountApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .modelContainer(for: Schema(versionedSchema: AccountSchemaV1.self), migrationPlan: AccountMigrationPlan.self)
        }
    }
}
