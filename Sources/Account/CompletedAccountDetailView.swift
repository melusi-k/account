import SwiftData
import SwiftUI

/// Read-only completed account detail, rendered entirely from the immutable snapshot:
/// later edits, endings or deletions of source commitments never change what is shown
/// here (AC-025, contract section 5).
struct CompletedAccountDetailView: View {
    let snapshotID: UUID

    @Environment(\.modelContext) private var modelContext
    @Query private var matches: [CompletedAccountSnapshotRecord]

    @State private var entries: [CompletedAccountEntrySnapshotRecord] = []
    @State private var allVersions: [CompletedAccountSnapshotRecord] = []
    @State private var confirmingReopen = false
    @State private var reopenError: String?
    @State private var amendmentAccountID: UUID?
    @State private var loadError: String?

    init(snapshotID: UUID) {
        self.snapshotID = snapshotID
        _matches = Query(filter: #Predicate<CompletedAccountSnapshotRecord> { $0.id == snapshotID })
    }

    private var snapshot: CompletedAccountSnapshotRecord? { matches.first }

    private var latestVersion: Int {
        AccountHistoryEngine.latestCompletedVersion(allVersions.map(\.versionNumber)) ?? (snapshot?.versionNumber ?? 1)
    }

    var body: some View {
        Group {
            if let loadError {
                ContentUnavailableView(
                    "Account unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
            } else if let snapshot {
                detail(snapshot)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Completed account")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .navigationDestination(item: $amendmentAccountID) { accountID in
            MonthlyWalkthroughView(accountID: accountID)
        }
        .confirmationDialog(
            "Amend this account?",
            isPresented: $confirmingReopen,
            titleVisibility: .visible
        ) {
            Button("Create working amendment") {
                reopen()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The completed version stays unchanged and remains the record. A separate working amendment is created for your changes; if one already exists, you resume it. The amendment becomes the latest completed record only when it is completed.")
        }
        .alert(
            "Could not amend",
            isPresented: Binding(
                get: { reopenError != nil },
                set: { if !$0 { reopenError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(reopenError ?? "")
        }
    }

    @ViewBuilder
    private func detail(_ snapshot: CompletedAccountSnapshotRecord) -> some View {
        List {
            Section {
                LabeledContent("Period", value: periodLabel(snapshot))
                LabeledContent(
                    "State",
                    value: AccountHistoryEngine.stateLabel(
                        completedVersion: snapshot.versionNumber,
                        latestCompletedVersion: latestVersion
                    )
                )
                LabeledContent(
                    "Completed",
                    value: snapshot.completedAt.formatted(date: .abbreviated, time: .shortened)
                )
            } footer: {
                Text("Shown as recorded at completion; not recalculated from later edits.")
            }

            if let summary = CompletionConversion.decodeSummary(snapshot.totalSummaryCanonicalJSON) {
                Section {
                    LabeledContent("Converted total", value: ConversionDisplay.totalLine(summary))
                    Text(ConversionDisplay.statusLine(summary))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    NavigationLink("Conversion details") {
                        ConversionDetailsView(snapshotID: snapshotID)
                    }
                } header: {
                    Text("Currency")
                } footer: {
                    Text("Your own recorded figures, converted with the rates saved at completion. Changing your primary currency or later rate moves never change this account.")
                }
            }

            Section("Answers") {
                ForEach(entries, id: \.id) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.commitmentName)
                            Spacer()
                            Text(answerLabel(entry.answerRawValue))
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.categoryLabel)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let amount = entry.amountCanonical, let currency = entry.currencyCode {
                            Text("\(amount) \(currency)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if let converted = entry.convertedAmountCanonical, let target = entry.targetCurrencyCode,
                               target != currency {
                                Text("Converted: \(converted) \(target)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let note = entry.note, !note.isEmpty {
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // #286: the review as it was frozen, including what proof the period said it had.
            Section {
                NavigationLink("Monthly review") {
                    CompletedReviewView(snapshotID: snapshotID)
                }
            } footer: {
                Text("What this period said when it was completed, including any proof attached to its payments.")
            }

            if allVersions.count > 1 {
                Section("Version history") {
                    ForEach(allVersions, id: \.id) { version in
                        NavigationLink {
                            CompletedAccountDetailView(snapshotID: version.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AccountHistoryEngine.stateLabel(
                                    completedVersion: version.versionNumber,
                                    latestCompletedVersion: latestVersion
                                ))
                                Text(version.completedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section {
                NavigationLink("Amendment history") {
                    AmendmentHistoryView(lineageKey: snapshot.periodLineageKey)
                }
                // Only the latest completed version may be amended; the store refuses
                // older versions too, so no path can fork the version lineage.
                if snapshot.versionNumber == latestVersion {
                    Button("Amend this account") {
                        confirmingReopen = true
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // iOS 26's floating tab bar overlaps the bottom of the list; keep the
            // amend controls clear of it.
            Color.clear.frame(height: 64)
        }
    }

    private func reopen() {
        do {
            let amendment = try AccountHistoryStore.reopen(snapshotID: snapshotID, in: modelContext)
            amendmentAccountID = amendment.id
        } catch AccountHistoryStoreError.unsavedChangesMustBeSaved {
            reopenError = "You have unsaved changes elsewhere. Save or discard those edits, then try starting the amendment again. The completed account is unchanged."
        } catch {
            reopenError = "The completed account is unchanged. The amendment could not be started; try again. \(error.localizedDescription)"
        }
    }

    private func reload() {
        do {
            entries = try AccountHistoryStore.snapshotEntries(snapshotID: snapshotID, in: modelContext)
            if let snapshot {
                allVersions = try AccountHistoryStore.completedVersions(
                    lineageKey: snapshot.periodLineageKey,
                    in: modelContext
                )
            }
            loadError = nil
        } catch {
            loadError = "The completed account could not be loaded. \(error.localizedDescription)"
        }
    }

    private func periodLabel(_ snapshot: CompletedAccountSnapshotRecord) -> String {
        guard let start = try? CivilDate(iso8601: snapshot.periodStartDateISO),
              let end = try? CivilDate(iso8601: snapshot.periodEndDateISO),
              let period = try? AccountingPeriod(startDate: start, endDate: end) else {
            return "\(snapshot.periodStartDateISO) – \(snapshot.periodEndDateISO)"
        }
        return MonthlyAccountEngine.periodLabel(period)
    }

    private func answerLabel(_ rawValue: String) -> String {
        AccountAnswer(rawValue: rawValue).map { AccountHistoryEngine.answerLabel($0) } ?? rawValue
    }
}
