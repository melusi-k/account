import Foundation
import SwiftUI

/// #197: the recorded walkthrough timings, on the screen that hands them out.
///
/// The export used to be a button that opened the share sheet straight from Settings, and the
/// sheet's whole body was built from an optional file URL. When that optional was nil the sheet
/// presented an empty panel: a full-height dark screen with nothing on it, which a person cannot
/// tell from a broken app. This screen always says what it holds, in words, before it offers to
/// hand it over, so "nothing recorded" is a sentence and never a blank panel.
struct WalkthroughTimingsView: View {
    @State private var summary = WalkthroughTimingsSummary(lines: [])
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
            if summary.lineCount == 0 {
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
                // #470: the steps an answer records come first, in the order an answer takes them,
                // so the ones that belong together are one screen rather than several. A step with
                // no reading is still listed: the screen says what an answer measures, not only
                // what happened to be written last.
                Section {
                    ForEach(summary.steps) { step in
                        HStack(alignment: .firstTextBaseline) {
                            Text(step.name)
                                .font(.footnote.monospaced())
                                .accessibilityIdentifier("walkthroughTimings.step.\(step.name)")
                            Spacer(minLength: 12)
                            if let milliseconds = step.milliseconds {
                                Text(Self.milliseconds(milliseconds))
                                    .font(.footnote.monospaced())
                                if step.count > 1 {
                                    // How many times this step was recorded, which is what says
                                    // whether the number beside it is one answer or the latest of
                                    // several.
                                    Text("\u{00d7}\(step.count)")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .accessibilityIdentifier("walkthroughTimings.step.\(step.name).count")
                                }
                            } else {
                                Text("not recorded")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Steps")
                } footer: {
                    Text("The latest reading of each step an answer measures, in the order the answer takes them, with how many times it was recorded. A step reads not recorded until an answer has written it.")
                }

                Section {
                    ForEach(summary.markers, id: \.self) { line in
                        Text(line)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("Markers, newest first")
                } footer: {
                    Text("\(summary.lineCount) lines recorded. A marker records when logging started or stopped, a restore, and the note field's focus. Export hands out the file itself, in the order it was written.")
                }
            }

            Section {
                Button("Export timings") { export() }
                    .disabled(summary.lineCount == 0)
                    .accessibilityIdentifier("walkthroughTimings.export")
                Button("Clear timings", role: .destructive) {
                    WalkthroughTimingsLog.clear()
                    reload()
                    message = "The recorded timings were cleared."
                }
                .disabled(summary.lineCount == 0)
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
        summary = WalkthroughTimingsSummary(lines: WalkthroughTimingsLog.lines())
    }

    /// One reading, in the same shape the file writes it, so the screen and the file say the same
    /// thing about the same measurement.
    private static func milliseconds(_ value: Double) -> String {
        String(format: "%.1f ms", value)
    }

    private func export() {
        do {
            exported = ExportedFile(url: try WalkthroughTimingsLog.exportURL())
        } catch {
            message = "The timings could not be prepared: \(error.localizedDescription)"
        }
    }
}
