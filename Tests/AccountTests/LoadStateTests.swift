import Foundation
import Testing
@testable import Account

/// #393: a failed read must never look like an empty one.
///
/// These tests hold the seam every screen reads through. What they cannot prove is the screen itself:
/// that a `failed` state reaches the person as words rather than as an empty list is a UI fact, and
/// the UI suite covers the screens that have one.
struct LoadStateTests {
    private struct ReadFailed: Error, LocalizedError {
        var errorDescription: String? { "The store could not be read." }
    }

    @Test func anEmptyResultIsLoadedAndNotAFailure() {
        let state = StoreRead.load { [Int]() }
        #expect(state.value?.isEmpty == true)
        #expect(state.failure == nil)
    }

    @Test func aThrownErrorIsAFailureAndCarriesNoValue() {
        let state: LoadState<[Int]> = StoreRead.load { () throws -> [Int] in throw ReadFailed() }
        #expect(state.value == nil)
        #expect(state.failure == "The store could not be read.")
    }

    @Test func theTwoStatesCannotBeConfused() {
        let empty: LoadState<[Int]> = .loaded([])
        let failed: LoadState<[Int]> = .failed("nope")
        #expect(empty.failure == nil)
        #expect(empty.value?.isEmpty == true)
        #expect(failed.value == nil)
        #expect(failed.failure == "nope")
    }
}
