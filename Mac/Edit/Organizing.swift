import Foundation

/// The folders and names of the footage for a connected model: what lies where and what is known about each thing, and
/// many changes at once as one step back. No file on the disk is ever moved or renamed.
extension Assistant {
    static let organizeHelp = """
    The list of footage of a project: folders in folders, what lies in which, and the names the person reads. Without \
    edits it shows the list with what the app knows (kind, length, what is said or heard, the name the file came with) \
    and its own guess where a thing belongs; storyboard shows the pictures. With edits it changes the list, all of them \
    or none, as one step back for the person. Nothing moves on the disk and nothing changes in the video. Edits: \
    {"do":"put","src":["M1","M2"],"in":"Sounds/Whooshes"} (folders that aren't there are made, "in":"" takes things out of \
    folders), {"do":"name","names":{"M1":"Door, slow","A3":"Market from above"}} ("" gives back the name it came with), \
    {"do":"make","folder":"Day 2/Interviews"}, {"do":"rename","folder":"Day 2","name":"Sunday"}, \
    {"do":"move","folder":"Whooshes","in":"Sounds"}, {"do":"remove","folder":"Old"} (what is in it goes one level up). \
    What the person has placed or named by hand stays as it is: such things are left out and the answer says so. Only \
    when the person has asked for exactly that, add "asked":true to the edit. Write folders and names in the person's \
    language, short, and give a name only when you know what is in the file: say what you left alone and why.
    """

    func organize(_ args: [String: Any]) async throws -> String {
        guard let list = args["edits"] as? [[String: Any]], !list.isEmpty else { return try await shelf(args) }
        guard list.count <= 500 else { throw EditError("at most 500 edits at once") }
        let (p, a) = try find(args, see: .text), id = p.id
        var doc = try await store.copy(id)
        guard a.trust == .direct || a.trust == .version && doc.versionBy == client else {
            throw EditError("nothing was done: in this project (edits: \(a.trust.rawValue)) you can't change the folders and names by yourself. Tell the person what you would put where, or that they can let you edit directly in the Bombocut window")
        }
        let base = args["base"] as? Int ?? seen[id] ?? doc.rev
        guard base > 0, base <= doc.rev else { throw EditError("the project is at revision \(doc.rev), there is no \(base). Look at it again") }
        // (said before anything is kept as a version)
        var tried = Organizing(doc, me: me, base: base)
        try tried.go(list)
        let title = (args["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Footage in folders", job = (args["job"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? title
        return try await change(id, a) { d in
            var o = Organizing(d, me: me, base: base)
            try o.go(list)
            let left = o.left.isEmpty ? "" : "\nleft as it was: " + o.left.joined(separator: "; ")
            guard o.shelf != d.shelf else { return "nothing changed, the project is at revision \(d.rev)" + left }
            let j = d.begin(job, by: me)
            d.arrange(title, who: me, job: j) { $0 = o.shelf }
            seen[id] = d.rev
            doc = d
            return "done, revision \(d.rev): \(o.did)" + left + "\n" + Self.tree(d)
        }
    }

    /// Folders with how much is in each.
    static func tree(_ d: ProjectDoc) -> String {
        let all = offered(d).map(\.media)
        var out: [String] = []
        for l in d.shelf.lines(all, closed: []) { if case .folder(let f, let depth, let n, _) = l { out.append(String(repeating: "  ", count: depth) + "\(f.name)/ \(n)") } }
        let loose = all.filter { d.shelf.place[$0] == nil }.count
        return out.isEmpty ? "no folders, \(all.count) things lie loose" : "folders:\n" + out.joined(separator: "\n") + "\nloose: \(loose)"
    }

    /// The list as a model reads it.
    private func shelf(_ args: [String: Any]) async throws -> String {
        var doc = try await copy(args)
        let src = args["src"] as? [String] ?? (args["src"] as? String).map { [$0] }
        let files = try src?.map { try doc.file($0) } ?? Self.offered(doc)
        guard !files.isEmpty else { throw EditError("there is no footage in this project yet. The person drops it into the window") }
        let began = Date(), left = await Ready.shared.wait(files, Patience.limit * 0.4, words: true)
        doc = try await copy(args)
        seen[doc.project.id] = doc.rev
        let now = files.map { f in doc.spoken.first { $0.media == f.media } ?? f }, shelf = doc.shelf
        // (sounds are listened to once, then it is known: what isn't heard in time is said the next time)
        let sounds = now.filter { Self.kind($0) == .sound }, ears = await Self.ears(sounds, until: began.addingTimeInterval(Patience.limit * 0.8)) { n in
            Patience.meter?.tell(Double(n) / Double(max(1, sounds.count)), "listening to sounds")
        }
        let by = Dictionary(now.map { ($0.media, $0) }) { a, _ in a }
        var out = ["revision \(doc.rev)"]
        if let left { out.append("NOTE: \(left)") }
        let deaf = sounds.filter { ears[$0.media] == nil }.count
        if deaf > 0 { out.append("NOTE: \(deaf) sounds weren't listened to yet, ask again in a moment") }
        for l in shelf.lines(now.map(\.media), closed: [], some: src != nil) {
            switch l {
            case .folder(let f, let depth, let n, _): out.append(String(repeating: "  ", count: depth) + "\(f.name)/ \(n)")
            case .file(let m, let depth): if let s = by[m] { out.append(String(repeating: "  ", count: depth) + Self.line(s, shelf, ears[m] ?? nil, heard: ears[m] != nil)) }
            }
        }
        if src == nil { out += ["", EditInput.always(), "(these two folders stay as they are, nothing here can be put into them)"] }
        return out.joined(separator: "\n")
    }

    static func kind(_ s: Spoken) -> FootageFile.Kind {
        if s.still == true { return .photo }
        if let k = Footage.known(s)?.kind { return k }
        return s.name.hasPrefix("M") ? .sound : .video
    }

    private static func ears(_ some: [Spoken], until: Date, _ tell: @escaping (Int) -> Void) async -> [String: Ear?] {
        let files = some.map { s in
            let inside = Paths.mediaURL(s.media)
            return (s.media, FileManager.default.fileExists(atPath: inside.path) ? inside : URL(fileURLWithPath: s.path ?? inside.path))
        }
        return await withTaskGroup(of: (String, Ear?).self) { g in
            var left = files[...], out: [String: Ear?] = [:]
            func next() { if Date() < until, let (m, u) = left.popFirst() { g.addTask { (m, try? await Ear.of(u)) } } }
            for _ in 0..<4 { next() }
            for await (m, e) in g { out[m] = .some(e); tell(out.count); next() }
            return out
        }
    }

    private static func line(_ s: Spoken, _ shelf: Shelf, _ ear: Ear?, heard: Bool) -> String {
        let k = Footage.known(s), kind = kind(s), came = s.title ?? s.name
        var t = "\(s.name) \"\(shelf.names[s.media] ?? came)\" \(kind.rawValue)"
        if kind != .photo, let l = s.length ?? k?.length { t += " \(l.short) s" }
        if shelf.names[s.media] != nil { t += ", came as \"\(came)\"" }
        if shelf.called.contains(s.media) { t += ", NAMED BY THE PERSON" }
        if shelf.mine.contains(s.media) { t += ", PLACED BY THE PERSON" }
        if let k, let p = k.problem { return t + ", can't be used: \(p)" }
        if let k, kind != .sound {
            if !k.tags.isEmpty { t += ", picture: " + k.tags.prefix(5).joined(separator: ", ") }
            if kind == .video, k.words.isEmpty { t += k.unheard == true ? ", someone speaks, not written down yet" : k.hasSound ? ", nobody speaks" : ", no sound" }
        }
        if let k, !k.words.isEmpty { t += ", says \"" + k.words.prefix(12).map(\.text).joined(separator: " ") + (k.words.count > 12 ? " ...\" (\(k.words.count) words)" : "\"") }
        if let e = ear {
            let top = e.top.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(4).filter { $0.value > 0.25 }
            t += top.isEmpty ? ", silence or nothing known in it" : ", sounds like " + top.map { "\($0.key.replacingOccurrences(of: "_", with: " ")) \(Int($0.value * 100)) %" }.joined(separator: ", ")
            if let b = k?.song, b.sure > 0.5 { t += ", \(Int(b.bpm.rounded())) BPM" }
            if let x = Sorting.written(e) { t += ", written in the file: \"\([x, e.artist].compactMap { $0 }.joined(separator: ", "))\"" }
        } else if kind == .sound, heard { return t + ", the file can't be read" }
        guard kind != .sound || heard else { return t }
        var item = Sorting.Item(file: s.media, name: came, kind: kind, length: s.length ?? 0, ear: ear)
        if let k, Footage.isHeard(s) || k.unheard == true { item.said = Sorting.Said(k) }
        let g = Sorting.guess(item), czech = AppLanguage.current == "cs"
        if let d = g.drawer { t += "; guess: \((d.inside.map { $0.name.said(czech) + "/" } ?? "") + d.name.said(czech))" + (shelf.names[s.media] == nil ? g.name.map { ", name \"\($0.said(czech))\"" } ?? "" : "") } else { t += "; no guess, \(g.why.en)" }
        return t
    }
}

/// Edits of the list one after another, on a copy of it. A wrong one stops all of them, what belongs to the person's hand
/// is left out and said.
struct Organizing {
    private(set) var shelf: Shelf
    private(set) var left: [String] = []
    private let doc: ProjectDoc, me: Who, base: Int
    private var put: Set<String> = [], named: Set<String> = [], folders = 0

    init(_ d: ProjectDoc, me: Who, base: Int) { (doc, shelf, self.me, self.base) = (d, d.shelf, me, base) }

    var did: String {
        let new = shelf.folders.filter { doc.shelf.folder($0.id) == nil }.count
        return [put.isEmpty ? nil : "\(put.count) put into place", named.isEmpty ? nil : "\(named.count) named", new == 0 ? nil : "\(new) new folders", folders == 0 ? nil : "\(folders) folders changed"].compactMap { $0 }.joined(separator: ", ")
    }

    mutating func go(_ list: [[String: Any]]) throws {
        for (k, e) in list.enumerated() {
            do { try one(e) } catch { throw EditError("nothing was done, edit \(k + 1): \((error as? EditError)?.text ?? "\(error)")") }
        }
    }

    private mutating func one(_ e: [String: Any]) throws {
        let asked = e["asked"] as? Bool == true
        func text(_ k: String) throws -> String {
            guard let t = e[k] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty else { throw EditError("\"\(k)\" is missing") }
            return t
        }
        switch e["do"] as? String {
        case "put":
            guard let names = e["src"] as? [String] ?? (e["src"] as? String).map({ [$0] }), !names.isEmpty, let into = e["in"] as? String else { throw EditError("put needs \"src\" (a list like [\"A1\"]) and \"in\" (a folder, \"\" for none)") }
            let files = try names.map { try doc.file($0) }
            // (a folder is made only when something goes into it)
            let old = try there(into), some = files.filter { free($0, asked, placing: true, at: old) }
            guard !some.isEmpty else { return }
            let to = try old ?? make(into)
            shelf.put(some.map(\.media), in: to, hand: false)
            put.formUnion(some.map(\.media))
        case "name":
            guard let names = e["names"] as? [String: Any] ?? (e["src"] as? String).flatMap({ s in (e["name"] as? String).map { [s: $0] } }), !names.isEmpty else { throw EditError("name needs \"names\" like {\"M1\": \"Door\"}") }
            for (src, name) in names.sorted(by: { $0.key < $1.key }) {
                guard let name = name as? String else { throw EditError("the name of \(src) has to be a text") }
                guard name.count <= 120, !name.contains("\n") else { throw EditError("the name of \(src) is too long") }
                let s = try doc.file(src)
                guard free(s, asked, placing: false, at: nil) else { continue }
                shelf.call(s.media, name == s.title ? nil : name, hand: false)
                named.insert(s.media)
            }
        case "make": _ = try make(try text("folder"))
        case "rename":
            let f = try find(try text("folder"))
            if try mine(f, asked) { shelf.rename(f, try text("name")); folders += 1 }
        case "move":
            let f = try find(try text("folder")), into = e["in"] as? String ?? ""
            guard try mine(f, asked) else { return }
            let to = try there(into) ?? make(into)
            guard shelf.fits(f, into: to) else { throw EditError("a folder can't go into itself") }
            shelf.move(f, into: to)
            folders += 1
        case "remove":
            let f = try find(try text("folder"))
            if try mine(f, asked) { shelf.remove(f); folders += 1 }
        default: throw EditError("\"do\" is put, name, make, rename, move or remove")
        }
    }

    /// Whether a model may touch this thing: not what the person did by hand, nor what they changed since it looked.
    private mutating func free(_ s: Spoken, _ asked: Bool, placing: Bool, at: UUID?) -> Bool {
        if placing, shelf.place[s.media] == at, at != nil { return false }
        if doc.tidied([s.media], since: base, but: me) != nil { left.append("\(s.name) (the person has changed it meanwhile)"); return false }
        guard !asked, (placing ? shelf.mine : shelf.called).contains(s.media) else { return true }
        left.append("\(s.name) (\(placing ? "placed" : "named") by the person)")
        return false
    }

    /// A folder somebody else has made or changed last is theirs.
    private mutating func mine(_ id: UUID, _ asked: Bool) throws -> Bool {
        guard doc.shelf.folder(id) != nil, let f = shelf.folder(id) else { return true }
        if doc.tidied([id.uuidString], since: base, but: me) != nil { left.append("the folder \(f.name) (the person has changed it meanwhile)"); return false }
        if asked || doc.log.last(where: { !$0.undone && $0.tidied?.contains(id.uuidString) == true })?.who == me { return true }
        left.append("the folder \(f.name) (it isn't yours)")
        return false
    }

    private func find(_ path: String) throws -> UUID {
        guard let f = try there(path) else { throw EditError("there is no folder \"\(path)\"") }
        return f
    }
    /// A folder by its path, or by its name when only one is called so. nil: there is none yet.
    private func there(_ path: String) throws -> UUID? {
        let p = path.trimmingCharacters(in: .whitespaces)
        if p.isEmpty { return nil }
        if let f = shelf.folders.first(where: { shelf.path($0.id) == p }) { return f.id }
        var at: UUID?, all = true
        for n in Self.parts(p) { guard let f = here(n, at) else { all = false; break }; at = f }
        if all, let at { return at }
        let same = shelf.folders.filter { $0.name.lowercased() == p.lowercased() }
        if same.count < 2 { return same.first?.id }
        throw EditError("more folders are called \"\(p)\", write the whole path: \(same.map { shelf.path($0.id) }.joined(separator: "; "))")
    }

    /// The folder of this path from the top, with those above it. nil: an empty path, that is outside of all folders.
    private mutating func make(_ path: String) throws -> UUID? {
        let p = Self.parts(path)
        guard p.count <= 8, p.allSatisfy({ $0.count <= 80 }) else { throw EditError("a folder is at most 8 deep and its name has at most 80 letters") }
        var at: UUID?
        for n in p { at = here(n, at) ?? shelf.make(n, in: at) }
        return at
    }
    private func here(_ name: String, _ at: UUID?) -> UUID? { shelf.folders.first { $0.inside == at && $0.name.lowercased() == name.lowercased() }?.id }
    private static func parts(_ p: String) -> [String] { p.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}
