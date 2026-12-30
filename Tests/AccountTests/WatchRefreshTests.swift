import Foundation
import SwiftData
import Testing
@testable import Account

/// #386: a Watch refresh answers, always.
///
/// The handler used to open a second `ModelContainer` with `try?` and return when it failed, so a
/// refresh that could not read the store did nothing and said nothing. These pin both outcomes: with
/// the app's store it publishes, and without one it reports a reason the Watch can show. The second
/// test is the one that fails if the silence comes back.
@MainActor
struct WatchRefreshTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    @Test func aRefreshWithTheAppsStorePublishesAndReportsNothing() throws {
        let store = try container()
        var published = 0
        var reasons: [String] = []

        WatchRefresh.run(
            container: store,
            failure: nil,
            publish: { _ in published += 1 },
            reportUnavailable: { reasons.append($0) }
        )

        #expect(published == 1)
        #expect(reasons.isEmpty)
    }

    @Test func aRefreshWithNoStoreReportsTheReasonInsteadOfGoingQuiet() {
        var published = 0
        var reasons: [String] = []

        WatchRefresh.run(
            container: nil,
            failure: "The store could not be opened.",
            publish: { _ in published += 1 },
            reportUnavailable: { reasons.append($0) }
        )

        #expect(published == 0)
        #expect(reasons == ["The store could not be opened."])
    }

    @Test func aRefreshBeforeTheStoreOpensStillSaysSomething() {
        var reasons: [String] = []

        WatchRefresh.run(
            container: nil,
            failure: nil,
            publish: { _ in },
            reportUnavailable: { reasons.append($0) }
        )

        #expect(reasons == ["The app's store is not open yet."])
    }
}
