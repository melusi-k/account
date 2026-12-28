import Testing
@testable import Account

/// #467: the ambiguous-separator refusal has to reach the person on every amount field, not only on the
/// commitment form. Before this, each screen collapsed every validation failure to "enter it as a number",
/// which tells someone who typed `1234,567` nothing about what to change.
@MainActor
struct AmbiguousAmountGuidanceTests {
    @Test func everyAmountFieldRefusesTheAmbiguousSeparator() {
        #expect(throws: FinancialAccountError.ambiguousAmountSeparator) {
            try AccountCopy.amount(from: "1234,567", currencyCode: "ZAR")
        }
        #expect(throws: BudgetError.ambiguousAmountSeparator) {
            try BudgetCopy.amount(from: "1234,567", currencyCode: "ZAR")
        }
        #expect(throws: IncomeError.ambiguousAmountSeparator) {
            try IncomeCopy.amount(from: "1234,567", currencyCode: "ZAR")
        }
        #expect(throws: TransactionError.ambiguousAmountSeparator) {
            try TransactionCopy.amount(from: "1234,567", currencyCode: "ZAR")
        }
    }

    @Test func everyAmountFieldSaysWhatToType() {
        let guidance = CurrencyPrecision.ambiguousSeparatorGuidance
        #expect(AccountCopy.message(for: FinancialAccountError.ambiguousAmountSeparator) == guidance)
        #expect(BudgetCopy.message(for: BudgetError.ambiguousAmountSeparator) == guidance)
        #expect(IncomeCopy.message(for: IncomeError.ambiguousAmountSeparator) == guidance)
        #expect(TransactionCopy.message(for: TransactionError.ambiguousAmountSeparator) == guidance)
        #expect(guidance.contains("thousands separator"))
        #expect(guidance.contains("1,234,567"))
    }

    @Test func textThatIsNotAmbiguousStillWorksOnEveryField() throws {
        #expect(try AccountCopy.amount(from: "1,234", currencyCode: "ZAR")?.canonicalValue == "1234")
        #expect(try BudgetCopy.amount(from: "1,234", currencyCode: "ZAR")?.canonicalValue == "1234")
        #expect(try IncomeCopy.amount(from: "1,234", currencyCode: "ZAR")?.canonicalValue == "1234")
        #expect(try TransactionCopy.amount(from: "1,234", currencyCode: "ZAR")?.canonicalValue == "1234")
    }
}
