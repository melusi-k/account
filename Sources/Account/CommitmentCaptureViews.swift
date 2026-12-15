import SwiftData
import SwiftUI

/// The capture control (#158): one control per due occurrence, offering paid, part paid or skipped.
/// Choosing an answer from the menu is the second tap; a part payment asks for one amount first.
/// A refused answer says why in a short alert, and nothing is changed when one comes back.
struct CommitmentCaptureControl: View {
    let offer: CommitmentCaptureOffer
    var onRecorded: () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @AppStorage("accountingDay") private var accountingDay = 1

    @State private var showingPartPaid = false
    @State private var partPaidText = ""
    @State private var refusal: String?

    var body: some View {
        Menu {
            if offer.canRecordPayment {
                Button {
                    record(.paid)
                } label: {
                    Label("Paid", systemImage: "checkmark")
                }
            }
            if offer.canRecordPartPayment {
                Button {
                    partPaidText = defaultPartPaidText
                    showingPartPaid = true
                } label: {
                    Label("Part paid", systemImage: "circle.lefthalf.filled")
                }
            }
            if offer.canSkip {
                Button {
                    record(.skipped)
                } label: {
                    Label("Skipped", systemImage: "forward")
                }
            }
        } label: {
            Label("Record", systemImage: "checkmark.circle")
                .font(.callout)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("Capture-\(offer.commitmentName)")
        .accessibilityLabel("Record \(offer.commitmentName), due \(formattedDate)")
        .accessibilityHint("Records the occurrence against the register as paid, part paid or skipped.")
        .sheet(isPresented: $showingPartPaid) {
            partPaidSheet
        }
        .alert("Nothing recorded", isPresented: Binding(
            get: { refusal != nil },
            set: { if !$0 { refusal = nil } }
        )) {
            Button("OK", role: .cancel) { refusal = nil }
        } message: {
            Text(refusal ?? "")
        }
    }

    // MARK: Part paid

    private var partPaidSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Amount", text: $partPaidText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("PartPaidAmount")
                } footer: {
                    Text("Only this much is recorded against \(formattedDate). The rest stays outstanding on the same occurrence; nothing else changes.")
                }
            }
            .navigationTitle("Part paid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showingPartPaid = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Record") {
                        recordPartPaid()
                    }
                    .disabled(enteredAmount == nil)
                }
            }
        }
    }

    private var enteredAmount: DecimalAmount? {
        guard let currencyCode = offer.currencyCode else { return nil }
        return try? DecimalAmount(value: normalizedAmountText, currencyCode: currencyCode)
    }

    /// A decimal keyboard offers a comma in some regions and the amount grammar takes a full stop.
    private var normalizedAmountText: String {
        partPaidText
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var defaultPartPaidText: String {
        guard let outstanding = offer.outstanding else { return "" }
        return NSDecimalNumber(decimal: outstanding).stringValue
    }

    private func recordPartPaid() {
        guard let amount = enteredAmount else { return }
        showingPartPaid = false
        record(.partPaid(amount))
    }

    // MARK: Applying the answer

    private func record(_ answer: CommitmentCaptureAnswer) {
        let outcome = CommitmentCapture.capture(
            answer,
            offer: offer,
            accountingDay: accountingDay,
            today: CivilDate.today(),
            in: modelContext
        )
        switch outcome {
        case .recorded:
            // The widget and Watch read a published snapshot, and a paid occurrence must not still
            // raise a reminder tomorrow morning.
            SharedSnapshotPublisher.publish(in: modelContext, accountingDay: accountingDay)
            refreshReminders()
            onRecorded()
        case .refused(let reason):
            refusal = reason
        }
    }

    private func refreshReminders() {
        let context = modelContext
        Task {
            await ReminderCoordinator.synchronizeReminders(
                in: context,
                scheduler: ReminderEnvironment.makeScheduler()
            )
        }
    }

    // MARK: Text

    private var formattedDate: String {
        offer.date.dateForPicker().formatted(date: .abbreviated, time: .omitted)
    }
}

/// One occurrence in the commitment detail: its date, what the register has settled against it, and
/// the same capture control the row uses. A skipped occurrence offers restore instead.
struct CommitmentOccurrenceCaptureRow: View {
    let offer: CommitmentCaptureOffer
    let state: CommitmentOccurrenceState
    var onRestore: (CivilDate) -> Void
    var onRecorded: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(formattedDate)
                    .strikethrough(state.isSkipped)
                Text(stateText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if state.isSkipped {
                Button("Restore") {
                    onRestore(state.date)
                }
                .buttonStyle(.borderless)
            } else if !state.isPaid {
                CommitmentCaptureControl(offer: offer, onRecorded: onRecorded)
            }
        }
    }

    private var stateText: String {
        if state.isSkipped { return "Skipped" }
        if state.isPaid { return "Paid" }
        if let outstanding = state.outstanding {
            let currency = state.amount?.currencyCode ?? ""
            let value = NSDecimalNumber(decimal: outstanding).stringValue
            return "\(currency) \(value) still to pay".trimmingCharacters(in: .whitespaces)
        }
        if state.isPartPaid { return "Part paid" }
        return "Nothing recorded yet"
    }

    private var formattedDate: String {
        state.date.dateForPicker().formatted(date: .abbreviated, time: .omitted)
    }
}
