import SwiftUI

/// SwiftUI sheets are presented above the root content. Cover the account's
/// window synchronously when its scene loses focus, including open editors.
struct SessionPrivacyCover: UIViewRepresentable {
    var protectedDataUnavailable = false

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ uiView: Anchor, context: Context) {
        uiView.protectedDataUnavailable = protectedDataUnavailable
        if protectedDataUnavailable { uiView.conceal() }
        else if uiView.window?.windowScene?.activationState == .foregroundActive { uiView.reveal() }
    }

    final class Anchor: UIView {
        private let cover = UIView()
        var protectedDataUnavailable = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            cover.removeFromSuperview()
            guard let scene = window?.windowScene else { return }
            center.addObserver(self, selector: #selector(conceal), name: UIScene.willDeactivateNotification, object: scene)
            center.addObserver(self, selector: #selector(conceal), name: UIScene.didEnterBackgroundNotification, object: scene)
            center.addObserver(self, selector: #selector(reveal), name: UIScene.didActivateNotification, object: scene)
            center.addObserver(self, selector: #selector(lock), name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
            if scene.activationState != .foregroundActive || protectedDataUnavailable { conceal() }
        }

        @objc func conceal() {
            guard let window else { return }
            cover.backgroundColor = .systemBackground
            cover.isOpaque = true
            cover.accessibilityViewIsModal = true
            cover.accessibilityIdentifier = "account.privacyCover"
            cover.frame = window.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(cover)
        }

        @objc func lock() {
            protectedDataUnavailable = true
            conceal()
        }

        @objc func reveal() {
            if !protectedDataUnavailable && UIApplication.shared.isProtectedDataAvailable {
                cover.removeFromSuperview()
            }
        }
    }
}
