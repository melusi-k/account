import PDFKit
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// #286: the evidence section on one payment, and the preview that opens from it.
//
// The section shows what is attached, adds a photo or a file through the system pickers, and removes
// one after asking. It never changes the payment: the footer says so, and nothing here can reach an
// amount, a date or a monthly answer.

/// The evidence attached to one payment.
struct PaymentEvidenceSection: View {
    /// The payment the evidence belongs to: a movement's own id.
    let paymentID: UUID
    var store: PaymentEvidenceStore = PaymentEvidenceStore()

    @State private var entries: [PaymentEvidence] = []
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showingFileImporter = false
    @State private var refusal: String?
    @State private var pendingRemoval: PaymentEvidence?
    @State private var previewing: PaymentEvidence?

    var body: some View {
        Section {
            if entries.isEmpty {
                Text("No proof attached.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("EvidenceNone")
            } else {
                ForEach(entries) { entry in
                    row(entry)
                }
            }
            if entries.count < PaymentEvidenceRules.maximumFilesPerPayment {
                PhotosPicker(selection: $pickedPhoto, matching: .images, photoLibrary: .shared()) {
                    Label("Attach a photo", systemImage: "photo")
                }
                .accessibilityIdentifier("AttachEvidencePhoto")
                Button {
                    showingFileImporter = true
                } label: {
                    Label("Attach a file", systemImage: "doc")
                }
                .accessibilityIdentifier("AttachEvidenceFile")
            }
        } header: {
            Text("Proof")
        } footer: {
            Text("A photo or a PDF you keep with this payment, up to \(PaymentEvidenceRules.maximumFilesPerPayment) files. It stays on this device and is never uploaded. It never changes the amount, the date or whether the payment counts.")
        }
        .onAppear(perform: refresh)
        .onChange(of: pickedPhoto?.itemIdentifier) { _, _ in
            guard let item = pickedPhoto else { return }
            loadPhoto(item)
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.pdf, .jpeg, .png, .heic],
            allowsMultipleSelection: false
        ) { result in
            importFile(result)
        }
        .alert("That file was not attached", isPresented: Binding(
            get: { refusal != nil },
            set: { if !$0 { refusal = nil } }
        )) {
            Button("OK", role: .cancel) { refusal = nil }
        } message: {
            Text(refusal ?? "")
        }
        .confirmationDialog(
            "Remove this file?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { removePending() }
            Button("Keep", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("The payment itself does not change. Only this file is removed from this device.")
        }
        .sheet(item: $previewing) { entry in
            PaymentEvidencePreview(
                evidence: entry,
                data: store.data(for: entry, paymentID: paymentID)
            )
        }
    }

    // MARK: Rows

    private func row(_ entry: PaymentEvidence) -> some View {
        let available = store.isAvailable(entry, paymentID: paymentID)
        return HStack(spacing: 12) {
            Button {
                if available { previewing = entry }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: entry.isPDF ? "doc.text" : "photo")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.displayName)
                            .foregroundStyle(.primary)
                        Text(available ? sizeText(entry) : "Not available on this device")
                            .font(.caption)
                            .foregroundStyle(available ? .secondary : .primary)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .disabled(!available)
            .accessibilityIdentifier("Evidence-\(entry.storedName)")
            .accessibilityHint(available ? "Opens a preview." : "This file is no longer on this device.")

            Button(role: .destructive) {
                pendingRemoval = entry
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove \(entry.displayName)")
        }
    }

    private func sizeText(_ entry: PaymentEvidence) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(entry.byteCount), countStyle: .file)
    }

    // MARK: Adding

    private func loadPhoto(_ item: PhotosPickerItem) {
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                refusal = "That photo could not be read."
                pickedPhoto = nil
                return
            }
            let contentType = item.supportedContentTypes.first ?? UTType.jpeg
            attach(data, contentType: contentType, originalName: nil)
            pickedPhoto = nil
        }
    }

    private func importFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let contentType = UTType(filenameExtension: url.pathExtension) ?? UTType.data
            attach(data, contentType: contentType, originalName: url.lastPathComponent)
        } catch {
            refusal = "That file could not be read."
        }
    }

    private func attach(_ data: Data, contentType: UTType, originalName: String?) {
        do {
            _ = try store.add(data, contentType: contentType, originalName: originalName, to: paymentID)
            refresh()
        } catch let error as PaymentEvidenceError {
            refusal = error.reason
        } catch {
            refusal = "That file could not be saved."
        }
    }

    // MARK: Removing

    private func removePending() {
        guard let entry = pendingRemoval else { return }
        pendingRemoval = nil
        do {
            try store.remove(entry, from: paymentID)
            refresh()
        } catch {
            refusal = "That file could not be removed."
        }
    }

    private func refresh() {
        entries = store.evidence(for: paymentID)
    }
}

/// One file, opened. An image is drawn as an image; a PDF is drawn by the system's own PDF view, so a
/// receipt keeps its pages and its text.
private struct PaymentEvidencePreview: View {
    let evidence: PaymentEvidence
    let data: Data?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let data, evidence.isPDF {
                    PDFDocumentView(data: data)
                } else if let data, let image = UIImage(data: data) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    }
                } else {
                    ContentUnavailableView(
                        "This file is not on this device",
                        systemImage: "questionmark.folder",
                        description: Text("It was attached to this payment on another device, or the file has been removed. Nothing was ever uploaded, so it cannot be downloaded again.")
                    )
                }
            }
            .navigationTitle(evidence.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// The system PDF view, wrapped for SwiftUI.
private struct PDFDocumentView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document == nil {
            view.document = PDFDocument(data: data)
        }
    }
}
