import SwiftData
import SwiftUI

enum TransactionCopy {
    static func amount(from text: String, currencyCode: String) throws -> DecimalAmount? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch CurrencyPrecision.validate(trimmed, currencyCode: currencyCode) {
        case .success(let amount):
            return amount
        case .failure(.ambiguousSeparator):
            throw TransactionError.ambiguousAmountSeparator
        case .failure:
            throw TransactionError.invalidAmountText
        }
    }

    static func message(for error: Error) -> String {
        if let error = error as? FinancialCategoryError {
            switch error {
            case .categoryArchived:
                return "That category is archived, so it cannot take a new movement. Restore it first."
            case .categoryNotFound:
                return "That category no longer exists."
            default:
                return "That category cannot be used for this movement."
            }
        }
        if let error = error as? TransactionAmendmentError {
            switch error {
            case .reasonRequired:
                return "A correction to a completed period needs a reason, so the audit says why."
            case .reasonTooLong(let max):
                return "That reason is too long. Keep it to \(max) characters."
            case .amendmentNeedsACompletedPeriod:
                return "That period is still open, so the movement can be edited directly instead of amended."
            case .transactionNotFound:
                return "That movement no longer exists."
            }
        }
        guard let error = error as? TransactionError else {
            return "That could not be saved. Nothing was changed."
        }
        switch error {
        case .transactionNotFound:
            return "That movement no longer exists."
        case .descriptionRequired:
            return "Say what the movement was."
        case .amountRequired:
            return "Enter the amount."
        case .amountNotPositive:
            return "Enter an amount greater than zero."
        case .ambiguousAmountSeparator:
            return CurrencyPrecision.ambiguousSeparatorGuidance
        case .invalidAmountText:
            return "Enter an amount like 1200.00, with no currency symbol."
        case .dateRequired:
            return "Choose the date the money moved."
        case .categoryRequired(kind: let kind):
            return "Choose a category for this movement."
        case .categoryNotAllowed(kind: let kind):
            return "A \(kind.rawValue) carries no category."
        case .categoryNotFound:
            return "That category no longer exists."
        case .commitmentLinkOnlyOnAnExpense:
            return "Only an expense can be a payment toward a commitment."
        case .incomeLinkOnlyOnIncome:
            return "Only income can answer an expectation."
        case .refundNeedsTheExpenseItOffsets:
            return "A refund has to name the expense it offsets."
        case .refundTargetMustBeAnExpense:
            return "A refund can only offset an expense."
        case .refundExceedsTheExpense(let remainingCanonical, let currencyCode):
            let remaining = Decimal(string: remainingCanonical) ?? 0
            let figure = remaining.formatted(.currency(code: currencyCode))
            return "The refunds on that expense may not add up to more than it cost. \(figure) of it is left to refund."
        case .expenseIsFixedByItsRefunds:
            return "An expense that has refunds cannot change its kind, amount, currency or category. Remove the refunds first."
        case .refundMustMatchTheExpense:
            return "The refund must be in the same category and currency as the expense it offsets."
        case .expenseHasRefunds:
            return "A refund is recorded against this expense, so remove the refund first."
        case .linkedExpectationNotFound:
            return "That expectation no longer exists."
        case .linkedCommitmentNotFound:
            return "That commitment no longer exists."
        case .savingsLinkOnlyOnAnExpense:
            return "Only an expense can be a contribution toward a savings goal."
        case .linkedSavingsGoalNotFound:
            return "That savings goal no longer exists."
        case .savingsGoalNeedsASavingsCategory:
            return "A contribution has to sit in a savings category. Choose a savings category for this movement."
        case .accountNotFound:
            return "That account no longer exists."
        case .accountArchived:
            return "That account is archived, so it cannot take a new movement. Restore it first."
        case .accountCurrencyMismatch:
            return "An account holds one currency, and this movement is in another. Choose an account in the same currency, or record the movement with no account."
        case .transferMustBeRecordedAsAPair:
            return "A transfer moves money between two accounts, so it is recorded as a pair. Use Record a transfer."
        case .transferSideCannotBeEdited:
            return "A transfer is one movement with two ends, so it cannot be edited on one side. Delete it and record it again."
        case .transferNeedsTwoAccounts:
            return "Choose the account the money left and the account it arrived in."
        case .transferAccountsMustDiffer:
            return "The two ends of a transfer must be different accounts."
        case .transferNeedsTheReceivedAmount:
            return "These accounts hold different currencies, so enter the amount that arrived."
        case .transferAmountsMustMatch:
            return "For one currency, the amount that left and the amount that arrived must be the same."
        case .completedPeriodRequiresAmendment:
            return "That period already has a completed account, so it can only change through an amendment."
        case .possibleDuplicate:
            return "A movement with the same type, amount, currency and date is already recorded."
        case .invalidAccountingDay:
            return "The accounting day in Settings is not valid, so the period cannot be worked out."
        }
    }
}
