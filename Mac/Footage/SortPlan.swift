import Foundation

extension Sorting.Said {
    init(_ f: FootageFile) {
        words = f.words.count
        let talk = f.sentences.reduce(0.0) { $0 + f.words[$1.to - 1].to - f.words[$1.from - 1].from }
        share = f.length > 0 ? min(1, talk / f.length) : 0
        // (the first few words, whole ones)
        var t = ""
        for w in f.words.prefix(8) {
            let next = t.isEmpty ? w.text : t + " " + w.text
            if next.count > 34 { break }
            t = next
        }
        begins = t.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?-"))
        unwritten = f.unheard == true
        voice = unwritten || !f.words.isEmpty || !f.talk.isEmpty || f.sounds.contains { $0.sure > FootageFile.sure && $0.name == "shout" }
        bpm = f.song.flatMap { $0.sure > 0.6 ? $0.bpm : nil }
    }
}

extension Shelf {
    /// Which folder a file goes to and what it is called from now on. nil: that stays.
    struct Sorted: Equatable {
        var file: String
        var to: Sorting.Drawer?
        var name: String?
    }

    /// What may be sorted without asking for it by hand: what lies loose or where the app has put it itself before.
    /// What the person has placed isn't here.
    func sortable(_ files: [String]) -> [String] {
        let ours = Set(folders.filter { $0.sort != nil }.map(\.id))
        return files.filter { f in !mine.contains(f) && place[f].map(ours.contains) ?? true }
    }

    /// The folder the app has made for this kind, wherever it was moved and whatever it is called now. `root`: only
    /// inside of this one.
    func drawer(_ d: Sorting.Drawer, in root: UUID? = nil) -> UUID? {
        let near = root.map(below)
        return folders.first { $0.sort == d.rawValue && $0.id != root && near?.contains($0.id) ?? true }?.id
    }

    /// Sorts files into folders, the missing ones are made. One with the right name is used too, also when the person
    /// made it. Nothing here is marked as done by hand.
    mutating func sort(_ some: [Sorted], in root: UUID? = nil, czech: Bool, id: (Int) -> UUID) {
        var n = 0
        func open(_ d: Sorting.Drawer) -> UUID {
            if let f = drawer(d, in: root) { return f }
            let up = d.inside.map(open) ?? root
            let names = [d.name.cs, d.name.en].map { $0.lowercased() }
            if let k = folders.firstIndex(where: { $0.inside == up && $0.sort == nil && names.contains($0.name.lowercased()) }) {
                folders[k].sort = d.rawValue
                return folders[k].id
            }
            n += 1
            return make(d.name.said(czech), in: up, sort: d.rawValue, id: id(n - 1))
        }
        for s in some {
            if let d = s.to { put([s.file], in: open(d), hand: false) }
            if let t = s.name { call(s.file, t, hand: false) }
        }
    }
}

extension Sorting {
    /// The same name twice says nothing: "Whoosh", "Whoosh 2".
    struct Names {
        private var taken: Set<String>
        private var last: [String: Int] = [:]
        init(_ taken: some Sequence<String>) { self.taken = Set(taken.map { $0.lowercased() }) }
        mutating func free(_ name: String) -> String {
            let l = name.lowercased()
            guard taken.contains(l) else { taken.insert(l); return name }
            var n = last[l] ?? 2
            while taken.contains("\(l) \(n)") { n += 1 }
            last[l] = n + 1
            taken.insert("\(l) \(n)")
            return "\(name) \(n)"
        }
    }
}
