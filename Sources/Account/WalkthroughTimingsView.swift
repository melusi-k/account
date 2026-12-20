import SwiftUI

/// #197: the recorded walkthrough timings, on the screen that hands them out.
///
/// The export used to be a button that opened the share sheet straight from Settings, and the
/// sheet's whole body was built from an optional file URL. When that optional was nil the sheet
/// presented an empty panel: a full-height dark screen with nothing on it, which a person cannot
/// tell from a broken app. This screen always says what it holds, in words, before it offers to
/// hand it over, so "nothing recorded" is a sentence and never a blank panel.
struct WalkthroughTimingsView: View {
    @State private var lines: [String] = []
    @State private var exported: ExportedFile?
    @State private var message: String?

    /// `sheet(item:)` needs an identity, and having one is the point: the sheet cannot present
    /// without a file, so it cannot present empty.
    private struct ExportedFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    var body: some View {
        List {
            if lines.isEmpty {
                Section {
                    Text("Nothing has been recorded yet.")
                        .accessibilityIdentifier("walkthroughTimings.empty")
                    Text("Turn on Log walkthrough timings, answer an entry in the monthly walkthrough, then come back here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("No timings")
                }
            } else {
                Section {
                    ForEach(lines.indices, id: \.self) { index in
                        Text(lines[index])
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("\(lines.count) recorded")
                } footer: {
                    Text("One line per measured step: the whole answer, each part of it, the snapshot publish and the live-activity push. A marker records when logging started or stopped, and when a restore ran.")
                }
            }

            Section {
                Button("Export timings") { export() }
                    .disabled(lines.isEmpty)
                    .accessibilityIdentifier("walkthroughTimings.export")
                Button("Clear timings", role: .destructive) {
                    WalkthroughTimingsLog.clear()
                    reload()
                    message = "The recorded timings were cleared."
                }
                .disabled(lines.isEmpty)
            }
        }
        .navigationTitle("Walkthrough timings")
        .onAppear(perform: reload)
        .sheet(item: $exported) { file in
            ShareSheet(items: [file.url])
        }
        .alert(
            "Walkthrough timings",
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func reload() {
        lines = WalkthroughTimingsLog.lines()
    }

    private func export() {
        do {
            exported = ExportedFile(url: try WalkthroughTimingsLog.exportURL())
        } catch {
            message = "The timings could not be prepared: \(error.localizedDescription)"
        }
    }
}
