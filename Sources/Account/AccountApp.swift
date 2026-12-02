import SwiftData
import SwiftUI

@main
struct AccountApp: App {
    private let modelContainer: ModelContainer = {
        do {
            #if DEBUG
            // The screenshot CI job launches with -seedScreenshotData and must start
            // from the same seeded state every run, never touching real data.
            if ScreenshotSeedData.isRequested {
                return try ModelContainer(
                    for: Schema(versionedSchema: AccountSchemaV1.self),
                    migrationPlan: AccountMigrationPlan.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
            }
            #endif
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
                #if DEBUG
                .task { @MainActor in
                    ScreenshotSeedData.seedIfRequested(in: modelContainer.mainContext)
                }
                #endif
        }
        .modelContainer(modelContainer)
    }
}
