import Foundation
import Testing
@testable import Account

/// What a due-morning reminder is allowed to say (#383). With names hidden the reminder says a
/// commitment is due and nothing else: no name, no amount, no currency.
struct DueReminderCopyTests {
    private func candidate(name: String, amount: DecimalAmount?) throws -> DueReminderCandidate {
        DueReminderCandidate(
            commitmentID: UUID(),
            commitmentName: name,
            date: try CivilDate(iso8601: "2026-12-24"),
            amount: amount
        )
    }

    @Test func withNamesShownTheReminderNamesTheCommitmentAndItsAmount() throws {
        let amount = try DecimalAmount(value: "450.00", currencyCode: "ZAR")
        let text = DueReminderCopy.text(for: try candidate(name: "Rent", amount: amount), hidesNames: false)
        #expect(text.title == "Rent is due today")
        // The amount reads the way the reminder has always read it: the canonical value, so 450
        // rather than 450.00, which is what the old scheduler printed too.
        #expect(text.body == "ZAR 450 due today. Mark it paid, part paid or skipped in account.")
    }

    @Test func withNamesShownAndNoAmountTheBodyStaysGeneric() throws {
        let text = DueReminderCopy.text(for: try candidate(name: "Water", amount: nil), hidesNames: false)
        #expect(text.title == "Water is due today")
        #expect(text.body == "Mark it paid, part paid or skipped in account.")
    }

    @Test func withNamesHiddenTheReminderCarriesNeitherNameNorAmount() throws {
        let amount = try DecimalAmount(value: "450.00", currencyCode: "ZAR")
        let text = DueReminderCopy.text(for: try candidate(name: "Rent", amount: amount), hidesNames: true)
        #expect(text.title == "A commitment is due today")
        #expect(text.body == "Mark it paid, part paid or skipped in account.")
        #expect(!text.title.contains("Rent"))
        #expect(!text.body.contains("450"))
        #expect(!text.body.contains("ZAR"))
    }
}
