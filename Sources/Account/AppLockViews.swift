import SwiftUI
import UIKit

/// Neutral privacy screen and lock screen. It never shows commitment names, amounts or notes.
struct AppLockOverlayView: View {
    let lock: AppLockCoordinator

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .accessibilityHidden(true)
                Text("account")
                    .font(.title2)
                if lock.isLocked {
                    if !lock.statusMessage.isEmpty {
                        Text(lock.statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Button("Unlock") {
                        Task { await lock.unlock() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
    }
}

/// Shows the shield in its own window above everything in the scene, including sheets
/// such as the add form, which a SwiftUI overlay cannot cover.
@MainActor
final class PrivacyWindowPresenter {
    private var window: UIWindow?

    func update(visible: Bool, lock: AppLockCoordinator) {
        if visible {
            if window == nil {
                window = makeWindow(lock: lock)
            }
            window?.isHidden = false
        } else {
            window?.isHidden = true
        }
    }

    private func makeWindow(lock: AppLockCoordinator) -> UIWindow? {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level.alert + 1
        window.rootViewController = UIHostingController(rootView: AppLockOverlayView(lock: lock))
        return window
    }
}
