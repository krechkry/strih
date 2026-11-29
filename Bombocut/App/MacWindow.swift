import SwiftUI
import UIKit

/// Mac: the app window's smallest size, its size the first time the app opens, and its title (BOMBOCUT, or the
/// open project's name). iPhone and iPad: nothing changes.
@MainActor
enum MacWindow {
    /// Smaller than this, the editor's panels and the timeline get cramped. In the app's own points: the Mac shows
    /// the iPad layout at 77 %, so this is about 850 x 585 on the Mac's screen.
    static let minimum = CGSize(width: 1100, height: 760)
    /// The first window: roomy, but never bigger than most of the screen. In the Mac's own screen points.
    static let first = CGSize(width: 1280, height: 860)
    private static let placedKey = "macWindowPlaced"
    private static weak var scene: UIWindowScene?

    /// Sets the window up once it exists (`MacWindowHook`).
    static func attach(_ s: UIWindowScene) {
        #if targetEnvironment(macCatalyst)
        guard scene !== s else { return }
        scene = s
        s.sizeRestrictions?.minimumSize = minimum
        if s.title.isEmpty { s.title = "BOMBOCUT" }
        // the first launch only: afterwards macOS brings the window back where and how big the user left it
        let d = UserDefaults.standard
        guard !d.bool(forKey: placedKey) else { return }
        d.set(true, forKey: placedKey)
        let screen = s.screen.bounds
        let w = min(first.width, screen.width * 0.85), h = min(first.height, screen.height * 0.85)
        let frame = CGRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h)
        s.requestGeometryUpdate(.Mac(systemFrame: frame)) { _ in }
        #endif
    }

    /// The window's title: the project's name while it's open, BOMBOCUT otherwise.
    static func title(_ name: String?) {
        #if targetEnvironment(macCatalyst)
        let t = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        scene?.title = t.isEmpty ? "BOMBOCUT" : t
        #endif
    }
}

extension View {
    /// Mac: hands the window to `MacWindow` once it is on screen. No effect on iPhone and iPad.
    func macWindow() -> some View {
        #if targetEnvironment(macCatalyst)
        background(MacWindowHook().frame(width: 0, height: 0).allowsHitTesting(false))
        #else
        self
        #endif
    }
}

#if targetEnvironment(macCatalyst)
private struct MacWindowHook: UIViewRepresentable {
    func makeUIView(context: Context) -> HookView { HookView() }
    func updateUIView(_ uiView: HookView, context: Context) {}

    final class HookView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let s = window?.windowScene { MacWindow.attach(s) }
        }
    }
}
#endif
