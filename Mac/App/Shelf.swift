import SwiftUI
@testable import Bombocut

// Favorites and categories over filters, effects and transitions. What is liked is kept the way the iPhone keeps it.

/// One of the small buttons over a gallery.
struct ShelfChip: Hashable, Identifiable { let id: String, name: String; var icon: String? }

struct ShelfChips: View {
    let all: [ShelfChip]
    @Binding var pick: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(all) { c in
                    let on = c.id == pick
                    Button { pick = c.id } label: {
                        Group { if let i = c.icon { Image(systemName: i).font(.system(size: 11, weight: .semibold)).frame(width: 14) } else { Text(c.name).font(.system(size: 12, weight: on ? .semibold : .medium)).lineLimit(1) } }
                            .foregroundStyle(on ? Ink.pick : Ink.soft).padding(.horizontal, 9).frame(height: 24)
                            .background(Capsule().fill(on ? Ink.pick.opacity(0.13) : Ink.control)).overlay(Capsule().stroke(on ? Ink.pick.opacity(0.7) : .clear)).contentShape(Capsule())
                    }.buttonStyle(.plain).help(c.name).accessibilityLabel(c.name).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(.horizontal, 12).padding(.vertical, 1)
        }.padding(.bottom, 8)
    }
}

/// What somebody likes in one gallery.
struct Likes {
    let key: String
    private static func read(_ key: String) -> [String] {
        let raw = UserDefaults.standard.string(forKey: key) ?? ""
        return key == Self.filters ? raw.split(separator: ",").map(String.init) : LibraryShelf.decode(raw)
    }
    static let filters = "likedFilters", effects = LibraryShelf.Library.effects.favoritesKey, cuts = LibraryShelf.Library.transitions.favoritesKey, gifs = LibraryShelf.Library.gifs.favoritesKey
    var all: Set<String> { Set(Self.read(key)) }
    static func flip(_ id: String, _ key: String) {
        UserDefaults.standard.set(LibraryShelf.encode(LibraryShelf.toggling(id, in: read(key))), forKey: key)
    }
}

/// A heart in the corner of a tile: always there on what is liked, otherwise under the mouse.
struct Liked: ViewModifier {
    let on: Bool, name: String, flip: () -> Void
    @State private var over = false
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if on || over {
                    Button(action: flip) {
                        Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? Ink.lime : .white).frame(width: 24, height: 24)
                            .background(Circle().fill(.black.opacity(0.5))).contentShape(Circle())
                    }.buttonStyle(.plain).padding(4).help(on ? L("Take it out of Favorites", "Vyndat z Oblíbených") : L("Add to Favorites", "Přidat do Oblíbených"))
                        .accessibilityLabel((on ? L("Take out of Favorites", "Vyndat z Oblíbených") : L("Add to Favorites", "Přidat do Oblíbených")) + " " + name)
                }
            }
            .mouseOver { over = $0 }
    }
}

extension CutTransition {
    /// What the iPhone calls it in its list of favorites.
    var likeID: String { style.map { "style.\($0.kind.rawValue)" } ?? "anim.\(kind.rawValue)" }
    var shelves: [String] { (style.map { TransitionItem.style($0.kind) } ?? .anim(kind)).categories }
}

/// A saved set of effects: a click puts all of them on, instead of what is there.
extension Session {
    /// Texts and drawn things take effects too, only no filter.
    var lettered: Set<UUID> { let all = pickedLayers; return all.isEmpty || all.count != picked.count || all.contains(where: \.takesFilter) ? [] : Set(all.map(\.id)).subtracting(p.locked) }
    /// What an effect would be on now.
    var wornFX: [ClipFX] { (lettered.isEmpty ? worn : p.looks(lettered)).first?.fxs ?? [] }
    /// It does something on what is selected (a tape is a look of a whole picture, letters have none).
    func fits(_ k: FXKind) -> Bool {
        if coat != nil, lettered.isEmpty || picksLayer { return k.onAdjustment }
        // (a Stack has no footage of its own: what needs one goes on the clips in it)
        if !pickedStacks.isEmpty, !k.fitsStack { return false }
        let some = pickedLayers.filter { $0.clip == nil }
        return some.isEmpty || some.allSatisfy(k.fits)
    }
    func effects(_ x: SavedFXStack) {
        let text = lettered, r = text.isEmpty ? coat : nil, layer = r == nil ? nil : coatLayer, ids = layer.map { [$0.id] } ?? (r == nil ? text.isEmpty ? aimed : text : [])
        guard !ids.isEmpty || r != nil else { return }
        let over = Dictionary(p.overlays.filter { $0.clip == nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), all = x.effects, put: (inout Looks) -> Void = { l in let o = over[l.id]; l.fxs = all.filter { f in r != nil ? f.kind.onAdjustment : o.map(f.kind.fits) ?? true } }
        guard r == nil || all.contains(where: { $0.kind.onAdjustment }) else { return Desk.shared.say(L("Nothing of it works on an adjustment layer. Select a clip.", "Na vrstvě úprav nic z toho nefunguje. Vyber klip."), bad: true) }
        if let r { return dress(r, x.name, put) }
        change(x.name, still: true) { $0.eachLook(ids, put) }
        if picked.isDisjoint(with: ids) { picked = ids }
        for f in all where f.kind == .censorBar { findFaces(ids, f.kind) }
    }
}
