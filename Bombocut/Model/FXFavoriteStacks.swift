import Foundation
import Combine

/// A saved stack of effects (iOS 1.5.2 37, Krystof 2026-12-22: "uložit Stack efektů do oblíbených"): the effects in
/// their order with all their settings, under a name. Saved from the Order list, shown first in the Effects
/// library's Favorites as a little deck of effect cards, a tap puts the whole stack on what is selected (instead of
/// its effects, one undo step). Effects have no keyframes, so there is nothing to keep or drop there. What belongs
/// to one clip only (Censor's tracking and found faces / eyes) is left out, like when an effect remembers its
/// settings (`CensorFX.remembered`).
struct SavedFXStack: Codable, Hashable, Identifiable {
    var extra = Extra()
    var id = UUID()
    var name: String
    var effects: [ClipFX]

    init(id: UUID = UUID(), name: String, effects: [ClipFX]) {
        self.id = id
        self.name = name
        self.effects = Self.cleaned(effects)
    }

    enum CodingKeys: String, CodingKey { case extra, id, name, effects }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        // an effect this app doesn't know (saved by a newer one) is left out, the rest still opens
        effects = FXStack.joined(nil, FXStack.decodeMore(c, forKey: .effects))
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// One of each kind, in order, without what belongs to one clip (Censor's tracking and analyses).
    static func cleaned(_ all: [ClipFX]) -> [ClipFX] {
        FXStack.joined(nil, all).map { f in
            var n = f
            if f.isCensor { n.censor = f.censorSettings.remembered }
            return n
        }
    }

    /// The name it gets when saved: the effects' names in order, "VHS Overlay + Wiggle" (translated by `title`).
    static func autoName(_ all: [ClipFX], title: (FXKind) -> String = { $0.title }) -> String {
        all.map { title($0.kind) }.joined(separator: " + ")
    }

    /// Whether `fxs` are this stack's effects (the deck lights up when they are on).
    func matches(_ fxs: [ClipFX]) -> Bool { Self.cleaned(fxs) == effects }

    /// The effects that work on what is selected (`fits`), in order: a text doesn't take VHS, a Stack no Censor.
    func fitting(_ fits: (FXKind) -> Bool) -> [ClipFX] { effects.filter { fits($0.kind) } }
}

/// The saved stacks, on the phone, the same in every project (`effect-stacks.json` in Documents).
final class FXFavoriteStacks: ObservableObject {
    static let shared = FXFavoriteStacks()
    static let fileName = "effect-stacks.json"

    @Published private(set) var all: [SavedFXStack]
    private let file: String
    private let lists: SyncedLists?

    /// `url` nil: kept in memory only (tests).
    init(url: URL? = Paths.docs.appendingPathComponent(FXFavoriteStacks.fileName)) {
        // read and saved one by one: a stack this version can't read stays in the file (iOS 1.5.2 41)
        file = url?.lastPathComponent ?? Self.fileName
        lists = url.map { SyncedLists(cloud: NSUbiquitousKeyValueStore.default, defaults: .standard, folder: $0.deletingLastPathComponent()) }
        all = lists?.load(SavedFXStack.self, file).filter { !$0.effects.isEmpty } ?? []
    }

    static func decode(_ data: Data) -> [SavedFXStack]? {
        guard let list = try? JSONDecoder().decode([SavedFXStack].self, from: data) else { return nil }
        return list.filter { !$0.effects.isEmpty }
    }

    static func encode(_ list: [SavedFXStack]) -> Data? { try? JSONEncoder().encode(list) }

    /// Saves `effects` (two or more make a stack) under its automatic name; the new one goes first. Nil: nothing to
    /// save.
    @discardableResult
    func add(_ effects: [ClipFX], title: (FXKind) -> String = { $0.title }) -> SavedFXStack? {
        let s = SavedFXStack(name: SavedFXStack.autoName(SavedFXStack.cleaned(effects), title: title), effects: effects)
        guard !s.effects.isEmpty else { return nil }
        all.insert(s, at: 0)
        save()
        return s
    }

    func rename(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].name = n
        save()
    }

    func delete(_ id: UUID) {
        all.removeAll { $0.id == id }
        lists?.delete([id.uuidString], file)
    }

    private func save() { lists?.save(all, file) }
}
