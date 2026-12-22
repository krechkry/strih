import SwiftUI

/// The Mac pointer over something you drag or click: left-right arrows over a trim edge, a hand over a small mark
/// you can click. iPhone and iPad keep their own pointer, nothing changes there.
enum PointerLook {
    case resizeLeftRight
    case resizeUpDown
    case pointingHand

    #if targetEnvironment(macCatalyst)
    /// The name of the matching `NSCursor` class property.
    fileprivate var cursorName: String {
        switch self {
        case .resizeLeftRight: return "resizeLeftRightCursor"
        case .resizeUpDown: return "resizeUpDownCursor"
        case .pointingHand: return "pointingHandCursor"
        }
    }
    #endif
}

extension View {
    /// On the Mac, the pointer takes this look while it is over the view (and goes back to the arrow when it leaves).
    func macPointer(_ look: PointerLook?) -> some View {
        #if targetEnvironment(macCatalyst)
        modifier(MacPointerModifier(look: look))
        #else
        self
        #endif
    }
}

#if targetEnvironment(macCatalyst)
private struct MacPointerModifier: ViewModifier {
    let look: PointerLook?
    @State private var inside = false

    func body(content: Content) -> some View {
        content
            // set again on every move: UIKit puts the arrow back now and then
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    inside = true
                    MacCursor.set(look?.cursorName ?? "arrowCursor")
                case .ended:
                    inside = false
                    MacCursor.set("arrowCursor")
                }
            }
            .onDisappear { if inside { inside = false; MacCursor.set("arrowCursor") } }
    }
}

/// AppKit's `NSCursor`, which a Mac Catalyst app can't name in Swift: reached by name at run time.
enum MacCursor {
    static func set(_ name: String) {
        guard let cls = NSClassFromString("NSCursor") as? NSObject.Type else { return }
        let get = NSSelectorFromString(name), apply = NSSelectorFromString("set")
        guard cls.responds(to: get), let cursor = cls.perform(get)?.takeUnretainedValue() as? NSObject,
              cursor.responds(to: apply) else { return }
        _ = cursor.perform(apply)
    }
}
#else
/// iPhone and iPad have no such pointer.
enum MacCursor { static func set(_ name: String) {} }
#endif
