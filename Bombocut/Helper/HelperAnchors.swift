import SwiftUI

/// Where the Helper can point. Every marked control reports its place on screen here (window points), so a
/// guide step only names an id ("editor.export", "tool.Speed") and the Helper finds it, wherever it is now.
/// A plain store, not published: the Helper reads it every frame, so marking lots of tools costs nothing.
@MainActor
final class HelperAnchors {
    static let shared = HelperAnchors()
    private var frames: [String: (rect: CGRect, token: UUID)] = [:]

    func set(_ id: String, _ rect: CGRect, token: UUID) { frames[id] = (rect, token) }

    /// Only the view that put it there takes it away (a new copy of the same control may already be in).
    func remove(_ id: String, token: UUID) { if frames[id]?.token == token { frames[id] = nil } }

    func rect(_ id: String) -> CGRect? { frames[id]?.rect }
}

private struct HelperAnchorModifier: ViewModifier {
    let id: String
    @State private var token = UUID()
    /// The last place, kept without redrawing anything (a class in @State).
    @State private var last = Place()

    final class Place { var rect: CGRect? }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                last.rect = $0
                HelperAnchors.shared.set(id, $0, token: token)
            }
            // back from a screen that covered it (the Photos picker): the place didn't change, so the geometry
            // doesn't report it again; put it back from here
            .onAppear { if let r = last.rect { HelperAnchors.shared.set(id, r, token: token) } }
            .onDisappear { HelperAnchors.shared.remove(id, token: token) }
    }
}

extension View {
    /// Marks a control so the Helper can fly to it and outline it (see `HelperGuides`).
    func helperAnchor(_ id: String) -> some View { modifier(HelperAnchorModifier(id: id)) }
}
