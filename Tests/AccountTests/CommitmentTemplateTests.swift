import Foundation
import SwiftData
import Testing
@testable import Account

struct CommitmentTemplateTests {
    @Test func everyTemplateMakesAValidDraft() throws {
        let day = try CivilDate(iso8601: "2026-01-01")
        for template in CommitmentTemplate.all {
            var draft = CommitmentDraft()
            draft.name = template.name
            draft.categoryID = UUID()
            draft.kind = .recurring
            draft.recurringFrequency = template.frequency
            draft.recurringFirstDueDate = day
            draft.recurringActivationDate = day
            #expect(CommitmentDraftValidation.validated(draft) != nil, "\(template.id)")
        }
    }

    @Test func yearlyTemplatesAreTheLicences() {
        let yearly = CommitmentTemplate.all.filter { $0.frequency == .yearly }.map(\.id)
        #expect(yearly == ["tvLicence", "licenceDisc"])
    }

    @Test func categoryIsMatchedByNameOrLeftForThePerson() throws {
        let rent = try #require(CommitmentTemplate.all.first { $0.id == "rent" })
        let housing = UUID()
        #expect(rent.categoryID(in: [(id: housing, name: "housing")]) == housing)
        #expect(rent.categoryID(in: [(id: UUID(), name: "Pets")]) == nil)
    }

    @Test func everyTemplateFindsAShippedCategory() {
        let shipped = StarterCategories.order.compactMap { key -> (id: UUID, name: String)? in
            guard let id = StarterCategories.id(forKey: key), let name = StarterCategories.names[key] else { return nil }
            return (id: id, name: name)
        }
        #expect(shipped.count == StarterCategories.order.count)
        for template in CommitmentTemplate.all {
            #expect(template.categoryID(in: shipped) != nil, "\(template.id)")
        }
    }
}
