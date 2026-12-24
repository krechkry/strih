import Foundation

/// The same sentence said more times, anywhere in the footage. People say it again until they like it, and whoever cuts
/// wants all tries next to each other. Only words are compared, which one is the best is for somebody else to choose.
enum Takes {
    struct Take: Equatable, Sendable {
        /// Which of the files, and which of its words.
        var file: Int, words: Range<Int>
        /// How much of the longest one it says, 0 to 1.
        var part = 1.0
    }

    private struct Phrase { var file: Int, words: Range<Int>, tokens: [String] }

    /// Groups of two or more, as they were filmed. The longest take of a group decides what belongs to it.
    static func find(_ files: [[Spoken.Word]]) -> [[Take]] {
        var all: [Phrase] = []
        for (f, words) in files.enumerated() {
            for p in Sign.phrases(words) { all.append(Phrase(file: f, words: p, tokens: words[p].map { plain($0.text) }.filter { !$0.isEmpty && !Checks.fillers.contains($0) })) }
        }
        var byStem: [String: [Int]] = [:]
        for (k, p) in all.enumerated() where p.tokens.count >= 3 { for s in Set(p.tokens.map(stem)) { byStem[s, default: []].append(k) } }
        // (words that are everywhere say nothing)
        let common = max(30, all.count / 8)
        var group = [Int?](repeating: nil, count: all.count), part = [Double](repeating: 1, count: all.count)
        let order = all.indices.filter { all[$0].tokens.count >= 3 }.sorted { (all[$1].tokens.count, $0) < (all[$0].tokens.count, $1) }
        for k in order where group[k] == nil {
            group[k] = k
            var shared: [Int: Int] = [:]
            for s in Set(all[k].tokens.map(stem)) { if let l = byStem[s], l.count <= common { for o in l where group[o] == nil { shared[o, default: 0] += 1 } } }
            for (o, n) in shared where n >= 2 {
                guard let much = alike(all[k].tokens, all[o].tokens) else { continue }
                (group[o], part[o]) = (k, much)
            }
        }
        var members: [[Int]] = Dictionary(grouping: all.indices.filter { group[$0] != nil }, by: { group[$0]! }).values.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
        /// Said in one go: no pause between, and not a whole speech.
        func goOn(_ x: (first: Int, last: Int), _ y: (first: Int, last: Int)) -> Bool {
            let a = all[x.last], b = all[y.first], f = files[a.file]
            return a.file == b.file && f[b.words.lowerBound].from - f[a.words.upperBound - 1].to < 1.2 && all[y.last].words.upperBound - all[x.first].words.lowerBound <= 45
        }
        // sentences that are always said one after another are one take
        var spans = members.map { m in m.map { (first: $0, last: $0) } }
        var k = 0
        while k < spans.count {
            let next = spans[k].map { $0.last + 1 }
            if let j = spans.firstIndex(where: { $0.map(\.first) == next }), j != k, zip(spans[k], spans[j]).allSatisfy(goOn) {
                for i in spans[k].indices { spans[k][i].last = spans[j][i].last }
                spans.remove(at: j)
                members.remove(at: j)
                if j < k { k -= 1 }
            } else { k += 1 }
        }
        return spans.map { s in
            s.map { x in
                let r = x.first...x.last, long = r.reduce(0) { $0 + all[$1].tokens.count }
                return Take(file: all[x.first].file, words: all[x.first].words.lowerBound..<all[x.last].words.upperBound, part: r.reduce(0) { $0 + part[$1] * Double(all[$1].tokens.count) } / Double(max(1, long)))
            }
        }
    }

    static func plain(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).filter { $0.isLetter || $0.isNumber } }
    private static func stem(_ s: String) -> String { String(s.prefix(4)) }

    /// The same word, also with another ending or heard a little differently.
    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let n = min(a.count, b.count), m = max(a.count, b.count)
        guard n >= 4, m - n <= 3 else { return false }
        let start = a.commonPrefix(with: b).count
        if start * 10 >= m * 7 || (start >= 4 && start >= n - 1) { return true }
        return distance(Array(a), Array(b)) <= m / 4
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in 1...b.count {
                let up = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
                corner = up
            }
        }
        return row[b.count]
    }

    /// How much of `long` the other one says (nil: it is another sentence). A start that was given up counts too.
    static func alike(_ long: [String], _ short: [String]) -> Double? {
        let (n, m) = (long.count, short.count)
        guard m >= 3, n >= m else { return nil }
        // the longest row of the same words in the same order
        var t = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 1...n { for j in 1...m { t[i][j] = same(long[i - 1], short[j - 1]) ? t[i - 1][j - 1] + 1 : max(t[i - 1][j], t[i][j - 1]) } }
        let hits = t[n][m]
        guard hits >= 3, Double(hits) >= 0.7 * Double(m) else { return nil }
        var (i, j, letters, first, last) = (n, m, 0, n, 0)
        while i > 0, j > 0 {
            if same(long[i - 1], short[j - 1]), t[i][j] == t[i - 1][j - 1] + 1 { letters += long[i - 1].count; first = i; last = max(last, i); i -= 1; j -= 1 } else if t[i - 1][j] >= t[i][j - 1] { i -= 1 } else { j -= 1 }
        }
        // (three little words that happen to be in a long sentence are not a try at it)
        guard letters >= 12, Double(last - first + 1) <= Double(m) * 1.6 + 1 else { return nil }
        return Double(hits) / Double(n)
    }
}

extension Overview {
    /// All tries at the same sentence next to each other, with what is measured about each.
    static func takes(_ all: [Shown]) async -> String {
        let said = all.map(\.words), found = await Task.detached { Takes.find(said) }.value
        guard !found.isEmpty else { return "nothing is said more than once" }
        var out = ["\(found.count) \(found.count == 1 ? "sentence is" : "sentences are") said more than once, in the order they were filmed. Only the words are compared. People usually say it again until they like it, so the last whole one is a good start, but look and read"]
        var size = 0
        for (n, g) in found.enumerated() {
            func words(_ t: Takes.Take) -> String { all[t.file].words[t.words].map(\.text).joined(separator: " ") }
            let best = g.max { $0.words.count * Int($0.part * 100) < $1.words.count * Int($1.part * 100) } ?? g[0]
            let s0 = all[best.file].words[best.words]
            var rows = ["\"\(short(words(best), 240))\""]
            for t in g {
                let s = all[t.file], w = s.words[t.words]
                guard let a = w.first?.from, let b = w.last?.to else { continue }
                var says: [String] = [t.part >= 0.85 ? "whole" : "\(Int(t.part * 100)) % of it"]
                let fill = w.filter { Checks.fillers.contains(Takes.plain($0.text)) }.count
                if fill > 0 { says.append("\(fill) \(fill == 1 ? "filler" : "fillers")") }
                let gaps = zip(w, w.dropFirst()).map { $1.from - $0.to }.filter { $0 > 0.7 }
                if !gaps.isEmpty { says.append("\(gaps.reduce(0, +).short) s of pauses inside") }
                says += s.signs.filter { $0.kind != .pause && $0.from < b && $0.to > a }.prefix(3).map(\.text)
                let seen = s.file.moments.filter { $0.at >= a && $0.at <= b && $0.face > 0.05 }
                if seen.count >= 2, seen.filter(\.front).count * 2 < seen.count { says.append("looks away") }
                let who = s.runs.filter { $0.words.overlaps(t.words) }.map { s.cast.tag($0.who) }
                if !who.isEmpty { says.append("said by \(who.joined(separator: ", "))") }
                let other = t == best || w.map({ Takes.plain($0.text) }) == s0.map({ Takes.plain($0.text) }) ? "" : ": \"\(short(w.map(\.text).joined(separator: " "), 110))\""
                rows.append("  \(s.name) w\(t.words.lowerBound + 1)-\(t.words.upperBound) \(a.short)-\(b.short) (\((b - a).short) s), \(says.joined(separator: ", "))\(other)")
            }
            let text = rows.joined(separator: "\n")
            size += text.count
            guard size < 15_000 else { out.append("(\(found.count - n) more, ask for fewer files with src)"); break }
            out.append(text)
        }
        return out.joined(separator: "\n")
    }
}
