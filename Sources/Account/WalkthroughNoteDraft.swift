import Foundation

/// The note a person is typing on the walkthrough, kept across the reload that follows
/// every answer.
///
/// Answering an entry writes to the store, reloads the entry list and pushes a
/// live-activity update. While the note lived in view state alone, that reload rewrote it
/// from the reloaded entry and the field was rebuilt under the keyboard, so the keystrokes
/// after the first word went nowhere: main's build-and-test run on 0157f25 left the field
/// holding "Paid" of "Paid from the joint account". The draft is keyed to the entry it
/// belongs to, so a reload of the same entry keeps what was typed, and only a change of
/// entry adopts the stored note.
struct WalkthroughNoteDraft: Equatable {
    /// The entry the draft belongs to; nil before the walkthrough opens on one.
    private(set) var entryID: UUID?

    /// What the field shows. Settable because the text field binds to it.
    var text: String

    init(entryID: UUID? = nil, text: String = "") {
        self.entryID = entryID
        self.text = text
    }

    /// Open on the entry at `index`, adopting its stored note.
    mutating func move(to entries: [WalkthroughEntry], at index: Int) {
        guard entries.indices.contains(index) else {
            entryID = nil
            text = ""
            return
        }
        entryID = entries[index].id
        text = entries[index].note ?? ""
    }

    /// Take a reloaded entry list without discarding what has been typed.
    ///
    /// For the same entry the draft stands as it is. The reload carries the note that was
    /// saved before typing began, and adopting it would delete characters the person can
    /// still see on screen. A different entry, or a draft with nothing in it, adopts the
    /// stored note.
    mutating func adoptReload(_ entries: [WalkthroughEntry], at index: Int) {
        guard entries.indices.contains(index) else {
            entryID = nil
            text = ""
            return
        }
        let entry = entries[index]
        guard entryID == entry.id else {
            entryID = entry.id
            text = entry.note ?? ""
            return
        }
        if text.isEmpty {
            text = entry.note ?? ""
        }
    }

    /// Whether the draft belongs to this entry.
    func belongs(to entry: WalkthroughEntry) -> Bool {
        entryID == entry.id
    }
}
