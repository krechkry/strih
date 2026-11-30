import SwiftUI
import UIKit

/// Mac: the app window's smallest size, its size the first time the app opens, and its title (BOMBOCUT, or the
/// open project's name). While the first-launch screens show, the window is a small setup window in the middle
/// (`setup(true)`); when they're done it grows to the editor's size (`setup(false)`). iPhone and iPad: nothing
/// changes.
@MainActor
enum MacWindow {
    /// Smaller than this, the editor's panels and the timeline get cramped. In the app's own points: the Mac shows
    /// the iPad layout at 77 %, so this is about 850 x 585 on the Mac's screen.
    static let minimum = CGSize(width: 1100, height: 760)
    /// The first window: roomy, but never bigger than most of the screen. In the Mac's own screen points.
    static let first = CGSize(width: 1280, height: 860)
    private static let placedKey = "macWindowPlaced"
    private static weak var scene: UIWindowScene?
    /// The setup screens want the small window.
    private static var wantSetup = false
    /// The window is the small setup window right now.
    private static var isSetup = false

    /// Sets the window up once it exists (`MacWindowHook`).
    static func attach(_ s: UIWindowScene) {
        #if targetEnvironment(macCatalyst)
        guard scene !== s else { return }
        scene = s
        if s.title.isEmpty { s.title = "BOMBOCUT" }
        if wantSetup {
            shrink(s)
            return
        }
        s.sizeRestrictions?.minimumSize = minimum
        // the first launch only: afterwards macOS brings the window back where and how big the user left it
        let d = UserDefaults.standard
        guard !d.bool(forKey: placedKey) else { return }
        d.set(true, forKey: placedKey)
        place(s, first)
        #endif
    }

    /// The first-launch screens (and the trial right after them) are showing: a small window that can't be resized.
    /// Off again: the window grows to the editor's first size in the middle of the screen.
    static func setup(_ on: Bool) {
        #if targetEnvironment(macCatalyst)
        wantSetup = on
        guard let s = scene else { return }
        if on {
            shrink(s)
        } else if isSetup {
            isSetup = false
            s.sizeRestrictions?.maximumSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            s.sizeRestrictions?.minimumSize = minimum
            s.sizeRestrictions?.allowsFullScreen = true
            UserDefaults.standard.set(true, forKey: placedKey)
            Task { @MainActor in
                for _ in 0..<8 {
                    guard !isSetup else { return }
                    place(s, first)
                    try? await Task.sleep(for: .milliseconds(250))
                    if let w = s.windows.first?.bounds.width, w >= minimum.width { return }
                }
            }
        }
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private static func shrink(_ s: UIWindowScene) {
        guard !isSetup else { return }
        isSetup = true
        s.sizeRestrictions?.minimumSize = CGSize(width: 400, height: 300)
        s.sizeRestrictions?.allowsFullScreen = false
        // right at launch macOS can still ignore the request: ask again until the window really is small, then
        // hold it at that size (the restrictions are in the app's points, the frame in the screen's)
        Task { @MainActor in
            for _ in 0..<12 {
                guard isSetup else { return }
                if let size = s.windows.first?.bounds.size, size.width > 100, size.width < minimum.width {
                    s.sizeRestrictions?.minimumSize = size
                    s.sizeRestrictions?.maximumSize = size
                    return
                }
                place(s, MacSetup.window)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// The window at `size` (screen points, at most 85 % of the screen) in the middle of the screen.
    private static func place(_ s: UIWindowScene, _ size: CGSize) {
        let screen = s.screen.bounds
        let w = min(size.width, screen.width * 0.85), h = min(size.height, screen.height * 0.85)
        let frame = CGRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h)
        s.requestGeometryUpdate(.Mac(systemFrame: frame)) { _ in }
    }
    #endif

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
