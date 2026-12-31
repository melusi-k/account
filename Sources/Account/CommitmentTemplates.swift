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
            categoryNames: ["Housing", "Home"]
        ),
        CommitmentTemplate(
            id: "rates",
            name: String(localized: "Municipal rates and services"),
            frequency: .monthly,
            categoryNames: ["Utilities", "Housing", "Home"]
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
            categoryNames: ["Utilities", "Personal"]
        ),
        CommitmentTemplate(
            id: "medicalAid",
            name: String(localized: "Medical aid"),
            frequency: .monthly,
            categoryNames: ["Health", "Medical", "Insurance"]
        ),
        CommitmentTemplate(
            id: "funeralCover",
            name: String(localized: "Funeral cover"),
            frequency: .monthly,
            categoryNames: ["Insurance", "Family"]
        ),
        CommitmentTemplate(
            id: "carInstalment",
            name: String(localized: "Car instalment"),
            frequency: .monthly,
            categoryNames: ["Transport", "Debt"]
        ),
        CommitmentTemplate(
            id: "carInsurance",
            name: String(localized: "Car insurance"),
            frequency: .monthly,
            categoryNames: ["Insurance", "Transport"]
        ),
        CommitmentTemplate(
            id: "schoolFees",
            name: String(localized: "School fees"),
            frequency: .monthly,
            categoryNames: ["Education", "Family"]
        ),
        CommitmentTemplate(
            id: "stokvel",
            name: String(localized: "Stokvel"),
            frequency: .monthly,
            categoryNames: ["Savings", "Family", "Personal"]
        ),
        CommitmentTemplate(
            id: "retailAccount",
            name: String(localized: "Store account"),
            frequency: .monthly,
            categoryNames: ["Debt", "Personal"]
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
            categoryNames: ["Transport"]
        )
    ]
}
