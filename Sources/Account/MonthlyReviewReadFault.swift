import Foundation

/// #393: the one read a test has asked the monthly review to fail, so the review's answer to a failed
/// read can be checked instead of argued about.
///
/// The review used to write `(try? read) ?? []` at each of its reads. A failed read then arrived as
/// "no goals", "no rows this period", "no contributions", and the review printed the resulting zeroes
/// as figures. A figure built from a read that failed is worse than a screen saying it could not load,
/// because nothing on the screen tells the reader which one they are looking at.
///
/// Nothing here is set outside a test, and a normal run never enters this file's `check`: the value is
/// nil, so every check returns without throwing.
@MainActor
enum MonthlyReviewReadFault {
    /// The name of the read a test has armed, or nil.
    static var failingRead: String?

    /// The names the review's own reads are checked under.
    enum Read {
        static let incomeEvents = "income-events"
        static let incomeReceipts = "income-receipts"
        static let savingsGoals = "savings-goals"
        static let periodTransactions = "period-transactions"
        static let savingsContributions = "savings-contributions"

        static let all: [String] = [
            incomeEvents,
            incomeReceipts,
            savingsGoals,
            periodTransactions,
            savingsContributions
        ]
    }

    /// Throws when a test has armed this read. Called immediately before the read it names.
    static func check(_ read: String) throws {
        guard failingRead == read else { return }
        throw MonthlyReviewReadError.armedByTest(read)
    }

    /// Clears the arming. Every test that sets one clears it, so a failure cannot leak into the next.
    static func clear() {
        failingRead = nil
    }
}

/// What the review reports when one of its reads could not be answered.
enum MonthlyReviewReadError: Error, LocalizedError, Equatable {
    case armedByTest(String)

    var errorDescription: String? {
        switch self {
        case .armedByTest:
            // A computed reason is not a view literal, so it is not extracted automatically: the whole
            // sentence goes through an explicit key (AGENTS.md, Localisation).
            return String(localized: "Part of this review could not be read, so its figures are not shown.")
        }
    }
}
