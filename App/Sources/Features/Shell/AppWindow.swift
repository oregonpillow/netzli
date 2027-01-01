import SwiftUI
import UIKit

/// One of the app's windows (07 › P8.1): the iPad can show Netzli in several, e.g. side by side or in Stage Manager.
/// Each has its own tabs and screens, and its own cover for App lock and the app switcher.
@MainActor
final class AppWindow {
    let navigator: Navigator
    /// UIKit's window that SwiftUI shows this one in.
    weak var window: UIWindow?
    private var cover: UIWindow?

    init(navigator: Navigator) {
        self.navigator = navigator
    }

    /// Shows `content` above the window: above its sheets and alerts too, which an overlay doesn't cover.
    func showCover(_ content: some View) {
        guard let scene = window?.windowScene else { return }
        let cover = cover ?? UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.rootViewController = UIHostingController(rootView: AnyView(content))
        cover.isHidden = false
        self.cover = cover
    }

    func hideCover() {
        cover?.isHidden = true
        cover = nil
    }
}

/// Finds UIKit's window a view is in, once it's in one.
struct WindowReader: UIViewRepresentable {
    let found: (UIWindow) -> Void

    func makeUIView(context: Context) -> Reader {
        Reader(found: found)
    }

    func updateUIView(_ view: Reader, context: Context) {}

    final class Reader: UIView {
        private let found: (UIWindow) -> Void

        init(found: @escaping (UIWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) isn't used")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { found(window) }
        }
    }
}
