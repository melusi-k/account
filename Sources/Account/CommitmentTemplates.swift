import Foundation

/// #390: static, data-only starting points for common South African household commitments.
/// A template only fills the add form. Nothing is saved until the person saves it, and no
/// amount or due date is guessed for them.
struct CommitmentTemplate: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let frequency: RecurrenceFrequency
    /// Category names to look for, best match first.
    let categoryNames: [String]

    func categoryID(in categories: [(id: UUID, name: String)]) -> UUID? {
        for wanted in categoryNames {
            if let match = categories.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) {
                return match.id
            }
        }
        return nil
    }

    static let version = 1

    static let all: [CommitmentTemplate] = [
        CommitmentTemplate(
            id: "rent",
            name: String(localized: "Rent or bond"),
            frequency: .monthly,
            categoryNames: ["Housing", "Home", "Household"]
        ),
        CommitmentTemplate(
            id: "rates",
            name: String(localized: "Municipal rates and services"),
            frequency: .monthly,
            categoryNames: ["Utilities", "Housing", "Home", "Household"]
        ),
        CommitmentTemplate(
            id: "electricity",
            name: String(localized: "Prepaid electricity"),
            frequency: .monthly,
            categoryNames: ["Utilities", "Household", "Home"]
        ),
        CommitmentTemplate(
            id: "internet",
            name: String(localized: "Home internet"),
            frequency: .monthly,
            categoryNames: ["Utilities", "Household", "Home"]
        ),
        CommitmentTemplate(
            id: "cellphone",
            name: String(localized: "Cellphone contract"),
            frequency: .monthly,
            categoryNames: ["Utilities", "Personal", "Household"]
        ),
        CommitmentTemplate(
            id: "medicalAid",
            name: String(localized: "Medical aid"),
            frequency: .monthly,
            categoryNames: ["Health", "Medical", "Insurance", "Financial"]
        ),
        CommitmentTemplate(
            id: "funeralCover",
            name: String(localized: "Funeral cover"),
            frequency: .monthly,
            categoryNames: ["Insurance", "Family", "Financial"]
        ),
        CommitmentTemplate(
            id: "carInstalment",
            name: String(localized: "Car instalment"),
            frequency: .monthly,
            categoryNames: ["Transport", "Debt", "Car"]
        ),
        CommitmentTemplate(
            id: "carInsurance",
            name: String(localized: "Car insurance"),
            frequency: .monthly,
            categoryNames: ["Insurance", "Transport", "Car"]
        ),
        CommitmentTemplate(
            id: "schoolFees",
            name: String(localized: "School fees"),
            frequency: .monthly,
            categoryNames: ["Education", "Family", "Household"]
        ),
        CommitmentTemplate(
            id: "stokvel",
            name: String(localized: "Stokvel"),
            frequency: .monthly,
            categoryNames: ["Savings", "Family", "Personal", "Financial"]
        ),
        CommitmentTemplate(
            id: "retailAccount",
            name: String(localized: "Store account"),
            frequency: .monthly,
            categoryNames: ["Debt", "Personal", "Financial"]
        ),
        CommitmentTemplate(
            id: "tvLicence",
            name: String(localized: "TV licence"),
            frequency: .yearly,
            categoryNames: ["Utilities", "Household", "Home"]
        ),
        CommitmentTemplate(
            id: "licenceDisc",
            name: String(localized: "Car licence disc"),
            frequency: .yearly,
            categoryNames: ["Transport", "Car"]
        )
    ]
}
