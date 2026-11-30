import SwiftUI

@main
struct AccountApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .modelContainer(for: AccountSchemaV1.self, migrationPlan: AccountMigrationPlan.self)
        }
    }
}
