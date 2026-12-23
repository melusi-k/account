import UIKit
import UniformTypeIdentifiers

/// The Share Extension (#398): it takes a photo or a PDF from another app's Share Sheet and writes
/// the original bytes into the App Group inbox. It decides nothing else.
///
/// Nothing is attached here, because attaching needs a payment and the app is where payments are
/// chosen. The extension's whole job is to get the file across the process boundary unchanged, and
/// to say plainly when the file is one evidence cannot hold rather than disappearing without a word.
final class ShareViewController: UIViewController {
    private let inbox = SharedEvidenceInbox()
    private let statusLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private var didStart = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center
        statusLabel.text = "Adding the file to account…"
        statusLabel.accessibilityIdentifier = "share.status"

        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.setTitle("Done", for: .normal)
        doneButton.addTarget(self, action: #selector(finish), for: .touchUpInside)
        doneButton.isHidden = true

        view.addSubview(statusLabel)
        view.addSubview(doneButton)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            doneButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            doneButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 16)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true
        Task { await receive() }
    }

    // MARK: - Receiving

    private func receive() async {
        var stored = 0
        var refusal: String?

        for provider in providers() {
            do {
                if try await store(provider) {
                    stored += 1
                }
            } catch let error as PaymentEvidenceError {
                refusal = error.reason
            } catch {
                refusal = "That file could not be read, so nothing was added."
            }
        }

        if stored > 0 {
            finish()
            return
        }
        // Nothing was written: say why, and let the person close the sheet themselves so the words
        // are readable rather than flashed past.
        statusLabel.text = refusal ?? "Evidence can be a photo or a PDF. Nothing here was either."
        doneButton.isHidden = false
    }

    private func providers() -> [NSItemProvider] {
        let items = extensionContext?.inputItems as? [NSExtensionItem]
        return items?.flatMap { $0.attachments ?? [] } ?? []
    }

    /// Writes the first thing the provider offers that evidence can hold. False when it offers
    /// nothing of a supported type, which is a refusal rather than a failure.
    private func store(_ provider: NSItemProvider) async throws -> Bool {
        for type in [UTType.pdf, UTType.jpeg, UTType.png, UTType.heic]
        where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            let data = try await load(provider, type)
            _ = try inbox.store(data: data, contentType: type, originalName: provider.suggestedName)
            return true
        }
        return false
    }

    private func load(_ provider: NSItemProvider, _ type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? PaymentEvidenceError.emptyFile)
                }
            }
        }
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
