import Foundation

/// Finding a font by its name, in all of them at once: the ones that come with the app, the iPhone's own and the
/// imported ones. Letter case, accents, spaces and dashes don't matter, a part of the name is enough. It knows the cuts
/// too: "figtree extrabold" is Figtree at 800.
enum FontSearch {
    enum Hit: Identifiable {
        case builtIn(CaptionFont, String)
        /// `cut`: the weight and slant that were asked for, nil when only the family was.
        case family(FontFamily, cut: Cut?)

        var id: String {
            switch self {
            case .builtIn(let f, _): return "builtin." + f.rawValue
            case .family(let f, _): return f.id
            }
        }

        var title: String {
            switch self {
            case .builtIn(_, let t): return t
            case .family(let f, _): return f.title
            }
        }
    }

    struct Cut: Equatable {
        var weight: Double?
        var italic = false
    }

    /// Lowercase letters and digits only, without accents.
    static func plain(_ s: String) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Where each word starts in the plain name, so "sans" finds DM Sans before a name with it inside a word.
    private static func tails(_ name: String) -> [String] {
        let words = name.split { !$0.isLetter && !$0.isNumber }.map { plain(String($0)) }
        return words.indices.map { words[$0...].joined() }
    }

    /// The best matches first: names that start with the text, then a word that does, then anywhere inside.
    static func find(_ text: String, in families: [FontFamily],
                     builtIn: [(font: CaptionFont, title: String)] = FontPicking.builtIn.map { ($0.font, $0.title) }) -> [Hit] {
        let q = plain(text)
        guard !q.isEmpty else { return [] }
        let all: [(names: [String], hit: Hit)] = builtIn.map { b in
            ([b.title, loc(b.title)], .builtIn(b.font, b.title))
        } + families.map { f in
            // the full name too, where the tile shows a shorter one (Bricolage Grotesque)
            (f.imported ? [f.title] : [f.title, f.id], .family(f, cut: nil))
        }
        var out: [(rank: Int, hit: Hit)] = []
        for (names, hit) in all {
            if let r = names.compactMap({ rank($0, q) }).min() { out.append((r, hit)) }
        }
        if out.isEmpty { out = withCut(q, all.map { ($0.names, $0.hit) }) }
        return out.sorted { a, b in
            a.rank != b.rank ? a.rank < b.rank
                : a.hit.title.localizedCaseInsensitiveCompare(b.hit.title) == .orderedAscending
        }.map(\.hit)
    }

    private static func rank(_ name: String, _ q: String) -> Int? {
        if plain(name).hasPrefix(q) { return 0 }
        if tails(name).contains(where: { $0.hasPrefix(q) }) { return 1 }
        return plain(name).contains(q) ? 2 : nil
    }

    /// A name and a cut after it. Only when no font has the whole text in its name (Archivo Black is a font).
    private static func withCut(_ q: String, _ all: [(names: [String], hit: Hit)]) -> [(rank: Int, hit: Hit)] {
        var best = 0
        var out: [(rank: Int, hit: Hit)] = []
        for (names, hit) in all {
            guard case .family(let fam, _) = hit else { continue }
            // the longest start of the text that is this font's name, or how one of its words starts
            var n = q.count - 1
            while n > 0 {
                let a = String(q.prefix(n))
                let whole = names.contains { plain($0) == a }
                if whole || (n >= 3 && names.contains { name in tails(name).contains { $0.hasPrefix(a) } }),
                   let cut = cut(String(q.dropFirst(n))) {
                    if n > best { best = n; out = [] }
                    if n == best { out.append((whole ? 0 : 1, .family(fam, cut: cut))) }
                    break
                }
                n -= 1
            }
        }
        return out
    }

    /// The cuts by name, in English and in the app's language.
    private static func cuts() -> [(name: String, cut: Cut)] {
        let also: [Double: [String]] = [100: ["Hairline"], 200: ["Ultra Light"], 400: ["Normal"], 600: ["Demi Bold"],
                                        800: ["Ultra Bold"], 900: ["Heavy"]]
        var out: [(String, Cut)] = []
        let slants = Set(["Italic", loc("Italic")].map(plain)).union(["oblique"])
        for w in stride(from: 100.0, through: 900.0, by: 100.0) {
            let n = FontPicking.weightName(w)
            for name in Set(([n, loc(n)] + (also[w] ?? [])).map(plain)) {
                out.append((name, Cut(weight: w)))
                for s in slants { out.append((name + s, Cut(weight: w, italic: true))) }
            }
        }
        for s in slants { out.append((s, Cut(italic: true))) }
        return out
    }

    /// The cut a text names. While it is still being written (extrab) the one it can only be, or none in particular.
    /// nil: it isn't the start of any.
    private static func cut(_ t: String) -> Cut? {
        let all = cuts()
        if let exact = all.first(where: { $0.name == t }) { return exact.cut }
        let may = all.filter { $0.name.hasPrefix(t) }
        guard let first = may.first else { return nil }
        let weights = Set(may.map(\.cut.weight))
        let italic = may.allSatisfy(\.cut.italic)
        return Cut(weight: weights.count == 1 ? first.cut.weight : nil, italic: italic)
    }
}
