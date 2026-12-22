import SwiftUI

/// The one presentation of a failed read.
///
/// The wording is neutral: the store could not be read, which is a fact about this attempt and not a
/// mistake the person made. It names the reason, and where the surface can read again it offers
/// that. It is never shown in place of an empty state; it is shown instead of one, so "nothing to
/// show" and "could not show it" cannot be mistaken for each other (#393).
struct CouldNotLoadSection: View {
    let subject: String
    let reason: String
    /// The read again, where the screen has one to offer. A screen that re-reads on every render
    /// passes nothing, rather than a button that would do nothing.
    var retry: (() -> Void)?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("\(subject) could not be loaded.", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let retry {
                    Button("Try again", action: retry)
                        .buttonStyle(.bordered)
                        .accessibilityHint("Reads the store again")
                }
            }
            .padding(.vertical, 4)
        }
    }
}
