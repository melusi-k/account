import Foundation
import Testing
@testable import Account

/// The note someone types must survive the reload that follows their answer.
///
/// Answering an entry writes to the store, reloads the entry list and pushes a live-activity
/// update. On main's build-and-test run for 0157f25 the field ended up holding "Paid" of
/// "Paid from the joint account": the reload landed under the keyboard and every character
/// after the first word was dropped. This drives that sequence directly, so the rule is
/// covered on every run instead of only when the walkthrough happens to be big enough for
/// the reload to land mid-word.
struct WalkthroughNoteDraftTests {
    private func entry(
        _ id: UUID,
        note: String? = nil,
        answer: AccountAnswer? = .kept
    ) -> WalkthroughEntry {
        WalkthroughEntry(
            id: id,
            commitmentID: UUID(),
            name: "Rent",
            categoryID: UUID(),
            categoryName: "Household",
            kind: .recurring,
            createdAt: Date(timeIntervalSince1970: 0),
            dueDate: nil,
            eligibleOccurrenceDates: [],
            amountCanonical: "100.00",
            currencyCode: "ZAR",
            isEnded: false,
            answer: answer,
            note: note,
            lastSavedAt: nil
        )
    }

    @Test func everyTypedCharacterSurvivesTheReloadThatFollowsAnAnswer() {
        let id = UUID()
        var draft = WalkthroughNoteDraft()
        draft.move(to: [entry(id)], at: 0)

        for character in "Paid from the joint account" {
            draft.text.append(character)
        }

        // The reload that follows answering: the same entry, with no stored note yet.
        draft.adoptReload([entry(id)], at: 0)

        #expect(draft.text == "Paid from the joint account")
    }

    @Test func aReloadDoesNotReplaceTypedTextWithTheNoteSavedBeforeTyping() {
        let id = UUID()
        var draft = WalkthroughNoteDraft()
        draft.move(to: [entry(id, note: "Paid")], at: 0)
        #expect(draft.text == "Paid")

        draft.text = "Paid from the joint account"
        draft.adoptReload([entry(id, note: "Paid")], at: 0)

        #expect(draft.text == "Paid from the joint account")
    }

    @Test func anUntouchedDraftAdoptsTheStoredNoteOnReload() {
        let id = UUID()
        var draft = WalkthroughNoteDraft()
        draft.move(to: [entry(id)], at: 0)
        #expect(draft.text.isEmpty)

        draft.adoptReload([entry(id, note: "Carried over")], at: 0)

        #expect(draft.text == "Carried over")
    }

    @Test func movingToAnotherEntryAdoptsThatEntrysStoredNote() {
        let first = UUID()
        let second = UUID()
        let entries = [entry(first), entry(second, note: "Second note")]
        var draft = WalkthroughNoteDraft()
        draft.move(to: entries, at: 0)
        draft.text = "Typed on the first"

        draft.move(to: entries, at: 1)

        #expect(draft.text == "Second note")
        #expect(draft.belongs(to: entries[1]))
    }

    @Test func aReloadThatShortensTheListClearsTheDraft() {
        let id = UUID()
        var draft = WalkthroughNoteDraft()
        draft.move(to: [entry(id)], at: 0)
        draft.text = "Typed"

        draft.adoptReload([], at: 0)

        #expect(draft.text.isEmpty)
        #expect(draft.entryID == nil)
    }
}
