import CryptoKit
import Foundation

// Presets and favorites on several devices (iOS 1.5.2 41). They used to travel as whole lists: two devices each with
// a new preset made offline, and one list replaced the other. Now every preset (and liked font, color, category) is
// merged on its own. The list itself stays in iCloud the way 1.5.1 and older read it; next to it goes a small note
// (`Mark`) for every item: when it was last changed and whether it was deleted, so a deleted one doesn't come back
// from a device that still has it.

/// A list as one device (or iCloud) has it.
struct MergeList: Equatable {
    struct Item: Equatable {
        var id: String
        var value: JSONValue
    }

    /// What is known about one item. Only counts while the item still is the one it was written for (`print`): an
    /// item changed by an older version, which knows no marks, stands without one.
    struct Mark: Codable, Hashable {
        /// When it was changed, in ms (1: before marks existed).
        var at: Int64
        var gone: Bool?
        var print: String?
        /// What it was before: an old copy that comes back from an older version is known as old.
        var was: [String]?
    }

    var items: [Item] = []
    var marks: [String: Mark] = [:]

    static let mostGone = 1000

    static func print(_ v: JSONValue) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let d = (try? enc.encode([v])) ?? Data()
        return SHA256.hash(data: d).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    func item(_ id: String) -> Item? { items.first { $0.id == id } }

    /// When the item was changed (0: nobody knows).
    private func time(_ i: Item, _ p: String) -> Int64 {
        guard let m = marks[i.id], m.gone != true, m.print == p else { return 0 }
        return m.at
    }

    /// Both lists as one, the same on every device. For each item the later change wins, a deletion too; without
    /// marks (from 1.5.1 and older) iCloud's item wins, unless it is only an older copy of ours. An item missing on
    /// one side without a mark that says it was deleted is never taken as deleted.
    static func merge(mine: MergeList, cloud: MergeList, now: Int64) -> MergeList {
        var out = MergeList()
        var kept: [String: Item] = [:]
        for id in Set(mine.items.map(\.id)).union(cloud.items.map(\.id)).union(mine.marks.keys).union(cloud.marks.keys) {
            let a = mine.marks[id], b = cloud.marks[id]
            let gone = max(a?.gone == true ? a!.at : 0, b?.gone == true ? b!.at : 0)
            func alive(_ l: MergeList) -> (item: Item, print: String, at: Int64)? {
                guard let i = l.item(id) else { return nil }
                let p = print(i.value), t = l.time(i, p)
                return gone > 0 && t <= gone ? nil : (i, p, t)
            }
            let m = alive(mine), c = alive(cloud)
            var was = Set(a?.was ?? []).union(b?.was ?? [])
            func keep(_ w: (item: Item, print: String, at: Int64), _ at: Int64, over other: String? = nil) {
                kept[id] = w.item
                if let other { was.insert(other) }
                was.remove(w.print)
                out.marks[id] = Mark(at: max(at, 1), print: w.print, was: was.isEmpty ? nil : Array(was.sorted().prefix(8)))
            }
            switch (m, c) {
            case (nil, nil):
                if gone > 0 { out.marks[id] = Mark(at: gone, gone: true) }
            case (let w?, nil), (nil, let w?):
                keep(w, w.at)
            case (let m?, let c?):
                if m.print == c.print { keep(m, max(m.at, c.at)); continue }
                if c.at > 0 {
                    let mineWins = m.at == c.at ? m.print > c.print : m.at > c.at
                    if mineWins { keep(m, m.at, over: c.print) } else { keep(c, c.at, over: m.print) }
                } else if m.at > 0, a?.was?.contains(c.print) == true || m.item.value.covers(c.item.value) {
                    keep(m, m.at)       // an older copy, or ours without what an older version doesn't know
                } else {
                    // changed in an older version
                    keep(c, m.at > 0 ? max(now, m.at + 1) : 1, over: m.print)
                }
            }
        }
        out.items = order(cloud.items, with: mine.items).compactMap { kept[$0.id] }
        // the deletions remembered: plenty, but not without end
        let dead = out.marks.filter { $0.value.gone == true }
        if dead.count > mostGone {
            for (id, _) in dead.sorted(by: { ($0.value.at, $0.key) > ($1.value.at, $1.key) }).dropFirst(mostGone) { out.marks[id] = nil }
        }
        return out
    }

    /// `first` in its order, with what only `second` has put after the same neighbour it had there.
    static func order(_ first: [Item], with second: [Item]) -> [Item] {
        var out: [Item] = []
        var have = Set<String>()
        for i in first where have.insert(i.id).inserted { out.append(i) }
        var at = 0
        for i in second {
            if let k = out.firstIndex(where: { $0.id == i.id }) {
                at = k + 1
            } else {
                out.insert(i, at: at)
                at += 1
            }
        }
        return out
    }

    /// Changed on this device just now: marks for what is new, different or no longer there.
    mutating func changed(_ id: String, now: Int64) {
        let old = marks[id]
        var was = Set(old?.was ?? [])
        if let p = old?.print { was.insert(p) }
        let at = max(now, (old?.at ?? 0) + 1)
        guard let i = item(id) else { marks[id] = Mark(at: at, gone: true); return }
        let p = Self.print(i.value)
        was.remove(p)
        marks[id] = Mark(at: at, print: p, was: was.isEmpty ? nil : Array(was.sorted().prefix(8)))
    }
}

extension JSONValue {
    /// `other` says nothing this one doesn't: the same, or with some fields missing.
    func covers(_ other: JSONValue) -> Bool {
        switch (self, other) {
        case (.object(let a), .object(let b)): return b.allSatisfy { k, v in a[k]?.covers(v) == true }
        case (.array(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { $0.covers($1) }
        default: return self == other
        }
    }
}

// MARK: - The lists

/// Apple's key-value store, or a stand-in for it in the tests.
protocol KeyValueCloud: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension NSUbiquitousKeyValueStore: KeyValueCloud {}

/// How a list is kept, on the device and (the same way) under its key in iCloud.
enum ListKind: Equatable {
    /// A file in Documents: a JSON list of objects with an "id".
    case file(String)
    /// A setting: texts with a separator between them.
    case words(Character)
    /// A setting: a JSON list of texts.
    case names
    /// A setting: a JSON object of texts.
    case map

    /// Nil: something this version can't read.
    func read(_ stored: Any?) -> [MergeList.Item]? {
        switch self {
        case .file:
            guard let d = stored as? Data, let all = try? JSONDecoder().decode([JSONValue].self, from: d) else { return nil }
            return all.map { MergeList.Item(id: $0["id"]?.text ?? "#" + MergeList.print($0), value: $0) }
        case .words(let sep):
            guard let s = stored as? String else { return nil }
            return s.split(separator: sep).map { MergeList.Item(id: String($0), value: .null) }
        case .names:
            guard let s = stored as? String else { return nil }
            if s.isEmpty { return [] }
            return (try? JSONDecoder().decode([String].self, from: Data(s.utf8)))?.map { MergeList.Item(id: $0, value: .null) }
        case .map:
            guard let s = stored as? String else { return nil }
            if s.isEmpty { return [] }
            return (try? JSONDecoder().decode([String: String].self, from: Data(s.utf8)))?
                .sorted { $0.key < $1.key }.map { MergeList.Item(id: $0.key, value: .string($0.value)) }
        }
    }

    func write(_ items: [MergeList.Item]) -> Any? {
        let enc = JSONEncoder()
        switch self {
        case .file: return try? enc.encode(items.map(\.value))
        case .words(let sep): return items.map(\.id).joined(separator: String(sep))
        case .names: return (try? enc.encode(items.map(\.id))).flatMap { String(data: $0, encoding: .utf8) }
        case .map:
            enc.outputFormatting = .sortedKeys
            return (try? enc.encode(Dictionary(items.map { ($0.id, $0.value.text ?? "") }) { a, _ in a })).flatMap { String(data: $0, encoding: .utf8) }
        }
    }
}

/// The presets and favorites of this device: reads and saves them item by item, and merges them with iCloud's.
/// Main thread only.
final class SyncedLists {
    static let shared = SyncedLists(cloud: NSUbiquitousKeyValueStore.default, defaults: .standard, folder: Paths.docs)

    /// Every list that follows the Apple ID, by its key in iCloud. Saved effect stacks stay on the device.
    static let kinds: [String: ListKind] = [
        "file.captionPresets": .file("caption-templates.json"),
        "file.textPresets": .file("text-presets.json"),
        "file.myFilters": .file("my-filters.json"),
        "favoriteColors": .words(";"),
        "likedFonts": .words(","),
        "likedFilters": .words(","),
        "filterCategories": .names,
        "filterFolders": .map,
    ]
    /// The store takes 1 MB in all, and nothing goes through once it is over.
    static let maxList = 400_000
    static let maxAll = 900_000

    private let cloud: KeyValueCloud
    private let defaults: UserDefaults
    private let folder: URL
    var now: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }

    init(cloud: KeyValueCloud, defaults: UserDefaults, folder: URL) {
        self.cloud = cloud
        self.defaults = defaults
        self.folder = folder
    }

    // MARK: Preset files

    /// The presets in a file, each read on its own: one this version can't read is left out here, not lost.
    func load<T: Codable>(_ type: T.Type, _ file: String) -> [T] { raw(file).compactMap { Self.read(type, $0) } }

    enum How {
        /// By hand, now.
        case changed
        /// The app's starting presets: `list` is the whole list, and nobody changed anything.
        case seeded
        /// A preset that came with an update: there from now on, but one deleted on another device stays deleted.
        case added
    }

    /// Saves the presets given: changed and new ones are written, unchanged ones stay exactly as they were in the
    /// file. What the file has and `list` doesn't stays too (it is one this version can't read, or it just came
    /// from iCloud): deleting is `delete`.
    func save<T: Codable & Identifiable>(_ list: [T], _ file: String, _ how: How = .changed) {
        var old = raw(file)
        var l = MergeList(items: [], marks: marks(file))
        var changed: [String] = []
        for x in list {
            guard let v = Self.tree(x), let id = v["id"]?.text else { continue }
            if let was = old.first(where: { $0.id == id }), let r = Self.read(T.self, was), Self.tree(r) == v {
                l.items.append(was)
            } else {
                l.items.append(MergeList.Item(id: id, value: v))
                changed.append(id)
            }
        }
        if how == .seeded { old.removeAll { Self.read(T.self, $0) != nil } }
        l.items = MergeList.order(l.items, with: old)
        if how != .seeded { for id in changed { l.changed(id, now: how == .added ? 1 : now()) } }
        write(l.items, file)
        setMarks(l.marks, file)
    }

    func delete(_ ids: [String], _ file: String) {
        var l = MergeList(items: raw(file).filter { !ids.contains($0.id) }, marks: marks(file))
        for id in ids { l.changed(id, now: now()) }
        write(l.items, file)
        setMarks(l.marks, file)
    }

    /// Deleted here or on another device: the app doesn't put it back by itself.
    func isDeleted(_ id: String, _ file: String) -> Bool { marks(file)[id]?.gone == true }
    /// Has been to iCloud, or was changed by hand: the app doesn't touch its look by itself.
    func isMarked(_ id: String, _ file: String) -> Bool { marks(file)[id] != nil }

    private static func read<T: Codable>(_ type: T.Type, _ i: MergeList.Item) -> T? {
        (try? JSONEncoder().encode(i.value)).flatMap { try? ProjectCoder.decode(type, from: $0) }
    }

    static func tree<T: Codable>(_ x: T) -> JSONValue? {
        (try? ProjectCoder.encode(x)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
    }

    private func raw(_ file: String) -> [MergeList.Item] {
        (try? Data(contentsOf: folder.appendingPathComponent(file))).flatMap { ListKind.file(file).read($0) } ?? []
    }

    private func write(_ items: [MergeList.Item], _ file: String) {
        guard let d = ListKind.file(file).write(items) as? Data else { return }
        let url = folder.appendingPathComponent(file)
        // a file that can't be read at all is put aside, not written over
        if let was = try? Data(contentsOf: url), !was.isEmpty, ListKind.file(file).read(was) == nil {
            try? FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("unreadable-\(now())-" + file))
        }
        try? d.write(to: url, options: .atomic)
    }

    // MARK: Marks (kept per list, on the device in the settings)

    private static func key(_ name: String) -> String {
        kinds.first { $0.value == .file(name) }?.key ?? name
    }

    private func marks(_ name: String) -> [String: MergeList.Mark] {
        defaults.data(forKey: "marks." + Self.key(name)).flatMap { try? JSONDecoder().decode([String: MergeList.Mark].self, from: $0) } ?? [:]
    }

    private func setMarks(_ m: [String: MergeList.Mark], _ name: String) {
        let key = Self.key(name)
        guard Self.kinds[key] != nil, m != marks(name) else { return }
        defaults.set(try? JSONEncoder().encode(m), forKey: "marks." + key)
    }

    /// Another Apple ID: what was deleted under the first one says nothing about this one's presets.
    func forgetMarks() {
        for key in Self.kinds.keys { defaults.removeObject(forKey: "marks." + key) }
    }

    // MARK: Merging

    /// Every list merged with iCloud's, both ways. The keys that changed on this device.
    @discardableResult
    func syncAll() -> [String] { Self.kinds.keys.sorted().filter { sync($0) } }

    /// One list merged with iCloud's and sent back when that is different; true if it changed on this device.
    @discardableResult
    func sync(_ key: String) -> Bool {
        guard let kind = Self.kinds[key] else { return false }
        let stored: Any?
        if case .file(let name) = kind { stored = try? Data(contentsOf: folder.appendingPathComponent(name)) } else { stored = defaults.object(forKey: key) }
        let theirs = cloud.object(forKey: key), theirMarks = cloud.object(forKey: "marks." + key)
        guard stored != nil || theirs != nil else { return false }

        var there = MergeList()
        if let theirs {
            // from a newer version in a way this one can't read: leave it alone
            guard let items = kind.read(theirs) else { return false }
            there.items = items
        }
        if let theirMarks {
            guard let d = theirMarks as? Data, let m = try? JSONDecoder().decode([String: MergeList.Mark].self, from: d) else { return false }
            there.marks = m
        }
        var here = MergeList(marks: marks(key))
        if let stored {
            if let items = kind.read(stored) { here.items = items } else if case .file = kind {} else { return false }
            catchUp(&here, kind)
        }
        let before = here.items
        // a starting preset nobody touched, put in here before the list came, and not in it: it was deleted there
        if theirs != nil, key == "file.captionPresets" {
            let fresh = TemplateStore.untouched { cloud.object(forKey: $0) as? Bool == true }
            here.items.removeAll { here.marks[$0.id] == nil && there.item($0.id) == nil && fresh.contains(MergeList.print($0.value)) }
        }

        let both = MergeList.merge(mine: here, cloud: there, now: now())
        let changed = both.items != before || stored == nil
        if changed, let v = kind.write(both.items) {
            if case .file(let name) = kind { write(both.items, name) } else { defaults.set(v, forKey: key) }
        }
        setMarks(both.marks, key)
        if both != there, let v = kind.write(both.items), let m = try? JSONEncoder().encode(both.marks), fits(key, v, m) {
            if both.items != there.items || theirs == nil { cloud.set(v, forKey: key) }
            if both.marks != there.marks { cloud.set(m, forKey: "marks." + key) }
        }
        return changed
    }

    /// Changes nobody marked. Favorites are plain settings: what is new there was added, what is missing taken out.
    /// A preset missing from its file was not deleted here (that is always marked), so it may come back.
    private func catchUp(_ l: inout MergeList, _ kind: ListKind) {
        let ids = Set(l.items.map(\.id))
        for (id, m) in l.marks where m.gone != true && !ids.contains(id) {
            if case .file = kind { l.marks[id] = nil } else { l.changed(id, now: now()) }
        }
        let first = l.marks.isEmpty
        for i in l.items {
            if case .file = kind {
                // changed by an older version that was installed over this one, nobody knows when
                if let m = l.marks[i.id], m.gone != true, m.print != MergeList.print(i.value) { l.changed(i.id, now: 0) }
            } else if let m = l.marks[i.id] {
                if m.gone == true || m.print != MergeList.print(i.value) { l.changed(i.id, now: now()) }
            } else if !first {
                l.changed(i.id, now: now())
            }
        }
    }

    private func fits(_ key: String, _ value: Any, _ marks: Data) -> Bool {
        func size(_ v: Any?) -> Int { (v as? Data)?.count ?? (v as? String)?.utf8.count ?? 0 }
        guard size(value) < Self.maxList else { return false }
        let others = Self.kinds.keys.filter { $0 != key }.reduce(0) { $0 + size(cloud.object(forKey: $1)) + size(cloud.object(forKey: "marks." + $1)) }
        return others + size(value) + marks.count < Self.maxAll
    }
}
