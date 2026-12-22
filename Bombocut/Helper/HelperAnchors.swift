import SwiftUI

/// Where the Helper can point. Every marked control reports its place on screen here (window points), so a
/// guide step only names an id ("editor.export", "tool.Speed") and the Helper finds it, wherever it is now.
/// A plain store, not published: the Helper reads it every frame, so marking lots of tools costs nothing.
@MainActor
final class HelperAnchors {
    static let shared = HelperAnchors()
    /// Every copy of a control that marks the same id, newest last. Two copies live at once while the tool bar
    /// swaps (the clip tools fade out, the general tools fade in, both with a Captions button): the old one
    /// reports its place once more while it leaves and then takes only its own place away, so the new one stays.
    private var frames: [String: [(rect: CGRect, token: UUID)]] = [:]
    /// Bombo's practice project is on top (`HelperSandbox`): the Helper only sees the practice editor's
    /// controls, never the user's own editor under it (both mark the same ids).
    var practice = false

    private static func key(_ id: String, practice: Bool) -> String { practice ? "practice|" + id : id }

    func set(_ id: String, _ rect: CGRect, token: UUID, practice: Bool = false) {
        let k = Self.key(id, practice: practice)
        var list = frames[k] ?? []
        if let i = list.firstIndex(where: { $0.token == token }) { list[i].rect = rect } else { list.append((rect, token)) }
        frames[k] = list
    }

    /// Only the view that put it there takes it away (a new copy of the same control may already be in).
    func remove(_ id: String, token: UUID, practice: Bool = false) {
        let k = Self.key(id, practice: practice)
        frames[k]?.removeAll { $0.token == token }
        if frames[k]?.isEmpty == true { frames[k] = nil }
    }

    func rect(_ id: String) -> CGRect? { frames[Self.key(id, practice: practice)]?.last?.rect }

    /// Every control on screen now, by id (the screenshot robot writes them next to each shot).
    var all: [String: CGRect] {
        var out: [String: CGRect] = [:]
        for (k, v) in frames {
            guard let r = v.last?.rect else { continue }
            if practice { if k.hasPrefix("practice|") { out[String(k.dropFirst(9))] = r } }
            else if !k.hasPrefix("practice|") { out[k] = r }
        }
        return out
    }
}

/// Views inside Bombo's practice project mark their controls apart from the user's own (`HelperAnchors.practice`).
extension EnvironmentValues {
    @Entry var helperPractice = false
}

private struct HelperAnchorModifier: ViewModifier {
    /// nil: not marked (one of many alike, only the first is: the first cut button on screen).
    let id: String?
    @State private var token = UUID()
    /// The last place, kept without redrawing anything (a class in @State).
    @State private var last = Place()
    @Environment(\.helperPractice) private var practice

    final class Place { var rect: CGRect? }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                last.rect = $0
                if let id { HelperAnchors.shared.set(id, $0, token: token, practice: practice) }
            }
            // back from a screen that covered it (the Photos picker): the place didn't change, so the geometry
            // doesn't report it again; put it back from here
            .onAppear { if let id, let r = last.rect { HelperAnchors.shared.set(id, r, token: token, practice: practice) } }
            .onDisappear { if let id { HelperAnchors.shared.remove(id, token: token, practice: practice) } }
            // marked or not any more (the first of many changed): hand the id over
            .onChange(of: id) { old, new in
                if let old { HelperAnchors.shared.remove(old, token: token, practice: practice) }
                if let new, let r = last.rect { HelperAnchors.shared.set(new, r, token: token, practice: practice) }
            }
    }
}

extension View {
    /// Marks a control so the Helper can fly to it and outline it (see `HelperGuides`).
    func helperAnchor(_ id: String) -> some View { modifier(HelperAnchorModifier(id: id)) }

    /// Marks it only when `on` (the first of many alike), without changing the view when that flips.
    func helperAnchor(_ id: String, if on: Bool) -> some View { modifier(HelperAnchorModifier(id: on ? id : nil)) }
}
