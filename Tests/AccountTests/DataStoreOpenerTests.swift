import Foundation
import SwiftData
import Testing
@testable import Account

/// Stage 2 verification work package: the store recovery retry path, covering both
/// repeated failure and successful recovery, without hosting the app.
@MainActor
struct DataStoreOpenerTests {
    private struct StoreError: Error, Equatable {
        let attempt: Int
    }

    private nonisolated func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(versionedSchema: AccountCurrentSchema.self),
            migrationPlan: AccountMigrationPlan.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    @Test
    func repeatedFailureKeepsTheRecoveryStateAndRetriesTheSameOpen() throws {
        var attempts = 0
        var opener = DataStoreOpener {
            attempts += 1
            return .failure(StoreError(attempt: attempts))
        }

        guard case .failure(let initialError) = opener.result else {
            Issue.record("Expected the first open to fail")
            return
        }
        let initial = try #require(initialError as? StoreError)
        #expect(initial == StoreError(attempt: 1))

        opener.retry()
        opener.retry()

        guard case .failure(let latestError) = opener.result else {
            Issue.record("Expected repeated opens to keep failing")
            return
        }
        let latest = try #require(latestError as? StoreError)
        #expect(latest == StoreError(attempt: 3))
        #expect(attempts == 3)
    }

    @Test
    func retryRecoversAfterFailuresAndNeverReopensAnOpenStore() throws {
        var attempts = 0
        var opener = DataStoreOpener {
            attempts += 1
            if attempts < 3 {
                return .failure(StoreError(attempt: attempts))
            }
            do {
                return .success(try self.makeInMemoryContainer())
            } catch {
                return .failure(error)
            }
        }

        guard case .failure = opener.result else {
            Issue.record("Expected the first open to fail")
            return
        }

        opener.retry()
        guard case .failure(let secondError) = opener.result else {
            Issue.record("Expected the second open to fail")
            return
        }
        let second = try #require(secondError as? StoreError)
        #expect(second == StoreError(attempt: 2))

        opener.retry()
        guard case .success = opener.result else {
            Issue.record("Expected the third open to recover the store")
            return
        }
        #expect(attempts == 3)

        // A successful store is never re-opened by further retries.
        opener.retry()
        #expect(attempts == 3)
        guard case .success = opener.result else {
            Issue.record("Expected the store to stay open")
            return
        }
    }
}

