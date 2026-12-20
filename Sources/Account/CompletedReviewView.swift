import SwiftData
import SwiftUI

// #286: the completed period's review, read from the payload that was frozen when it was completed.
//
// Two facts sit side by side and are never merged into one. What the period said at completion, which
// cannot change, and what is on this device now, which can. A file deleted last week does not rewrite
// the period, and a period completed before proof was ever recorded is not a period without proof.

/// What a completed line says about proof, in the two halves that must stay separate.
enum CompletedReviewEvidence {
    /// The frozen sentence, from the count written at completion. Nil when the payload has no count,
    /// which is a period completed before this existed: the caller says so in its own words rather
    /// than showing a zero that would accuse someone of not attaching what they were never offered.
    static func frozenLabel(_ frozen: Int?) -> String? {
        guard let frozen else { return nil }
        switch frozen {
        case 0: return "No proof was attached when this period was completed."
        case 1: return "1 payment had proof when this period was completed."
        default: return "\(frozen) payments had proof when this period was completed."
        }
    }

    /// What a period with no recorded count says instead of a number.
    static let notRecordedLabel = "Proof was not recorded when this period was completed."

    /// How many of the line's payments carry a file on this device right now.
    ///
    /// The payload's source ids are the records the line was built from, so this counts the payments
    /// among them. It is deliberately not matched against the frozen count: the payload records how
    /// many payments had proof, not which ones, and inventing a pairing would be a guess dressed as a
    /// fact.
    static func availablePayments(sourceIDs: [String], store: PaymentEvidenceStore = PaymentEvidenceStore()) -> Int {
        sourceIDs
            .compactMap(UUID.init(uuidString:))
            .filter { store.count(for: $0) > 0 }
            .count
    }

    /// The second sentence: what is on this device now. Nil when nothing was recorded at completion,
    /// because there is no frozen set to compare against.
    static func currentLabel(_ now: Int, frozen: Int?) -> String? {
        guard let frozen else { return nil }
        if now == 0 {
            return frozen == 0
                ? "No files are on this device now."
                : "The files attached at completion are not on this device any more."
        }
        if now == 1 { return "1 payment on this line has proof on this device now." }
        return "\(now) payments on this line have proof on this device now."
    }
}

/// The frozen monthly review of one completed period, read-only.
struct CompletedReviewView: View {
    let snapshotID: UUID
    var store: PaymentEvidenceStore = PaymentEvidenceStore()

    @Environment(\.modelContext) private var modelContext
    @State private var payload: MonthlyReviewPayloadV1?
    @State private var loaded = false

    var body: some View {
        List {
            if !loaded {
                ProgressView()
            } else if let payload {
                Section {
                    LabeledContent("Period", value: "\(payload.periodStartISO) to \(payload.periodEndISO)")
                } footer: {
                    Text("This is the review as it was written when the period was completed. Later edits, and files removed since, do not change it.")
                }

                ForEach(payload.sections, id: \.kind) { section in
                    Section {
                        if section.state == ReviewSectionState.notConfigured.rawValue {
                            Text(section.note ?? "Nothing was set up for this part of the period.")
                                .foregroundStyle(.secondary)
                        } else if section.lines.isEmpty {
                            Text("Nothing recorded.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(section.lines, id: \.key) { line in
                                lineView(line)
                            }
                        }
                    } header: {
                        Text(section.title)
                    } footer: {
                        if !section.gaps.isEmpty {
                            Text(section.gaps.joined(separator: " "))
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "No review was kept for this account",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("This period was completed before the monthly review was stored with it. The account itself is unchanged.")
                )
            }
        }
        .navigationTitle("Monthly review")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func lineView(_ line: MonthlyReviewPayloadV1.Line) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line.title)
            if let planned = line.planned {
                LabeledContent("Planned", value: money(planned, line.currencyCode))
            }
            if let actual = line.actual {
                LabeledContent("Recorded", value: money(actual, line.currencyCode))
            }
            Text(MonthlyReviewCopy.lineStateLabel(line.state))
                .font(.footnote)
                .foregroundStyle(.secondary)

            // #286: the two halves, in this order, and never added together.
            if let frozen = CompletedReviewEvidence.frozenLabel(line.evidenceCount) {
                Text(frozen)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let current = CompletedReviewEvidence.currentLabel(
                    CompletedReviewEvidence.availablePayments(sourceIDs: line.sourceIDs, store: store),
                    frozen: line.evidenceCount
                ) {
                    Text(current)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if line.key.hasPrefix("commitment|") {
                // Only a commitment line is built from payments, so only it can carry proof. Income
                // and category lines say nothing at all rather than a sentence about a thing they
                // never had.
                Text(CompletedReviewEvidence.notRecordedLabel)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let explanation = line.explanation {
                Text(explanation)
                    .font(.footnote)
            }
        }
    }

    private func money(_ canonical: String, _ currencyCode: String?) -> String {
        guard let currencyCode else { return canonical }
        return "\(canonical) \(currencyCode)"
    }

    private func load() {
        guard !loaded else { return }
        payload = try? MonthlyReviewManagement.frozenReview(
            snapshotID: snapshotID,
            in: modelContext
        )
        loaded = true
    }
}
