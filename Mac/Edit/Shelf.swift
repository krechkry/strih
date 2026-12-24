import Foundation

/// How the footage of a project is put in order: folders in folders, what lies in which, and names people understand.
/// It lives next to the project, never in the project's own file, and no file on the disk is ever moved or renamed by it.
/// A project without folders simply has an empty one.
struct Shelf: Codable, Equatable {
    struct Folder: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        /// The folder it lies in, nil: on the top.
        var inside: UUID?
        /// What the app puts here when it sorts by itself ("music"), so it finds the folder again under any name.
        var sort: String?
    }

    var folders: [Folder] = []
    /// In which folder a file lies. One that isn't here lies loose.
    var place: [String: UUID] = [:]
    /// Names given instead of those the files came with.
    var names: [String: String] = [:]
    /// What the person put where it is by their own hand (in a folder or out of one), and what they named themselves.
    /// Nothing sorts or renames these by itself.
    var mine: Set<String> = []
    var called: Set<String> = []
    /// Taken out of the project: the list doesn't show it, a step back returns it. The file on the disk stays.
    var gone: Set<String> = []

    var isEmpty: Bool { self == Shelf() }

    init() {}
    enum CodingKeys: String, CodingKey { case folders, place, names, mine, called, gone }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        folders = try c.decodeIfPresent([Folder].self, forKey: .folders) ?? []
        place = try c.decodeIfPresent([String: UUID].self, forKey: .place) ?? [:]
        names = try c.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
        mine = try c.decodeIfPresent(Set<String>.self, forKey: .mine) ?? []
        called = try c.decodeIfPresent(Set<String>.self, forKey: .called) ?? []
        gone = try c.decodeIfPresent(Set<String>.self, forKey: .gone) ?? []
        // (a folder inside one that isn't there, or in a ring, would never show)
        var have: Set<UUID> = []
        folders = folders.filter { have.insert($0.id).inserted }
        for k in folders.indices {
            if let i = folders[k].inside, !have.contains(i) || below(folders[k].id).contains(i) { folders[k].inside = nil }
        }
        place = place.filter { have.contains($0.value) }
    }

    // MARK: Looking

    func folder(_ id: UUID?) -> Folder? { id.flatMap { i in folders.first { $0.id == i } } }

    /// The folders right inside this one, by name, as in the Finder.
    func inside(_ id: UUID?) -> [Folder] {
        folders.filter { $0.inside == id }.sorted { a, b in
            let c = a.name.localizedStandardCompare(b.name)
            return c == .orderedSame ? a.id.uuidString < b.id.uuidString : c == .orderedAscending
        }
    }

    /// The way to a folder from the top, the folder itself last.
    func way(_ id: UUID?) -> [Folder] {
        var out: [Folder] = [], at = folder(id)
        while let f = at, !out.contains(where: { $0.id == f.id }) { out.insert(f, at: 0); at = folder(f.inside) }
        return out
    }

    /// "Sounds / Hits"
    func path(_ id: UUID?) -> String { way(id).map(\.name).joined(separator: " / ") }

    /// This folder and every one below it.
    func below(_ id: UUID) -> Set<UUID> {
        var out: Set<UUID> = [id], more = [id]
        while let f = more.popLast() { for k in folders where k.inside == f && out.insert(k.id).inserted { more.append(k.id) } }
        return out
    }

    /// Those of these files that lie in the folder, at any depth, in the order they came.
    func all(_ files: [String], in id: UUID) -> [String] {
        let b = below(id)
        return files.filter { f in place[f].map(b.contains) ?? false }
    }

    /// One line of the panel.
    enum Line: Equatable, Identifiable {
        case folder(Folder, depth: Int, count: Int, open: Bool)
        case file(String, depth: Int)
        var id: String { switch self { case .folder(let f, _, _, _): f.id.uuidString; case .file(let f, _): f } }
    }

    /// The panel from top to bottom: folders first, then what lies loose, the same in each folder. `files` come in the
    /// order they are shown. `some`: only a part of the footage is looked for, so folders without any of it are left out.
    func lines(_ files: [String], closed: Set<UUID>, some: Bool = false) -> [Line] {
        let lying = Dictionary(grouping: files) { place[$0] }
        let kids = Dictionary(grouping: folders) { $0.inside }.mapValues { k in Set(k.map(\.id)) }
        var counts: [UUID: Int] = [:]
        func count(_ id: UUID) -> Int {
            if let n = counts[id] { return n }
            counts[id] = 0   // (a ring of folders can't happen, and must never hang the window)
            let n = (lying[id]?.count ?? 0) + (kids[id] ?? []).reduce(0) { $0 + count($1) }
            counts[id] = n
            return n
        }
        var out: [Line] = []
        func add(_ id: UUID?, _ depth: Int) {
            guard depth < 40 else { return }
            for f in inside(id) {
                let n = count(f.id)
                if some, n == 0 { continue }
                let open = !closed.contains(f.id)
                out.append(.folder(f, depth: depth, count: n, open: open))
                if open { add(f.id, depth + 1) }
            }
            out += (lying[id] ?? []).map { .file($0, depth: depth) }
        }
        add(nil, 0)
        return out
    }

    // MARK: Changing

    /// The name, with a number when a folder next to it has it already.
    private func free(_ name: String, in id: UUID?, but me: UUID? = nil) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let have = Set(folders.filter { $0.inside == id && $0.id != me }.map { $0.name.lowercased() })
        guard have.contains(n.lowercased()) else { return n }
        return (2...).lazy.map { "\(n) \($0)" }.first { !have.contains($0.lowercased()) }!
    }

    @discardableResult
    mutating func make(_ name: String, in id: UUID? = nil, sort: String? = nil, id new: UUID = UUID()) -> UUID {
        folders.append(Folder(id: new, name: free(name, in: id), inside: id, sort: sort))
        return new
    }

    /// The folder with this name right there, made when there is none.
    mutating func have(_ name: String, in id: UUID? = nil, id new: @autoclosure () -> UUID = UUID()) -> UUID {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return folders.first { $0.inside == id && $0.name.lowercased() == n }?.id ?? make(name, in: id, id: new())
    }

    /// Files that came in folders keep them, one that is there already is used. `id`: where the ids of new ones come from.
    mutating func lay(_ files: [(file: String, way: [String])], into: UUID?, id: (Int) -> UUID) {
        var n = 0
        for (file, way) in files {
            var at = into
            for name in way { let new = id(n); at = have(name, in: at, id: new); if at == new { n += 1 } }
            put([file], in: at, hand: at != nil)
        }
    }

    mutating func rename(_ id: UUID, _ name: String) {
        guard let k = folders.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        folders[k].name = free(name, in: folders[k].inside, but: id)
    }

    /// Can't go into itself, nor into anything in it.
    func fits(_ id: UUID, into: UUID?) -> Bool { into.map { !below(id).contains($0) && folder($0) != nil } ?? true }

    mutating func move(_ id: UUID, into: UUID?) {
        guard let k = folders.firstIndex(where: { $0.id == id }), folders[k].inside != into, fits(id, into: into) else { return }
        folders[k].name = free(folders[k].name, in: into, but: id)
        folders[k].inside = into
    }

    /// The folder goes, everything in it moves one level up.
    mutating func remove(_ id: UUID) {
        guard let f = folder(id) else { return }
        folders.removeAll { $0.id == id }
        for k in folders.indices where folders[k].inside == id {
            folders[k].name = free(folders[k].name, in: f.inside, but: folders[k].id)
            folders[k].inside = f.inside
        }
        for (m, at) in place where at == id { place[m] = f.inside }
    }

    /// This folder and those in it go when nothing is left in them.
    mutating func clear(_ id: UUID) {
        let full = Set(place.filter { !gone.contains($0.key) }.values)
        for f in below(id) where full.isDisjoint(with: below(f)) { remove(f) }
    }

    /// `hand`: the person did it, so it stays where they put it.
    mutating func put(_ files: some Sequence<String>, in id: UUID?, hand: Bool) {
        guard id == nil || folder(id) != nil else { return }
        for f in files {
            place[f] = id
            if hand { mine.insert(f) } else { mine.remove(f) }
        }
    }

    /// nil or nothing: back to the name it came with.
    mutating func call(_ file: String, _ name: String?, hand: Bool) {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        names[file] = n.isEmpty ? nil : n
        if hand, !n.isEmpty { called.insert(file) } else { called.remove(file) }
    }

    /// What differs between two of these, by file (its place or name) and by folder.
    func changes(since o: Shelf) -> Set<String> {
        var out = Set(Set(place.keys).union(o.place.keys).filter { place[$0] != o.place[$0] })
        out.formUnion(Set(names.keys).union(o.names.keys).filter { names[$0] != o.names[$0] })
        out.formUnion(gone.symmetricDifference(o.gone))
        func byID(_ s: Shelf) -> [UUID: Folder] { Dictionary(s.folders.map { ($0.id, $0) }) { a, _ in a } }
        let a = byID(self), b = byID(o)
        out.formUnion(Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.map(\.uuidString))
        return out
    }
}
