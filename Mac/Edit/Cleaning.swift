import Foundation

/// What can leave a talk and nobody will miss it: long pauses, the "um"s, and sentences said again. It is found in the
/// words as they lie on the timeline, so it counts with everything that was cut before. Nothing is cut here: whoever
/// asks sees what would go first.
struct Cleaning: Equatable {
    /// A sentence said more times close to each other. One of them stays.
    struct Again: Equatable, Identifiable {
        var text: String
        /// Where the one that stays is, and what would go (with the silence around it).
        var stays: ClosedRange<Double>
        var goes: [ClosedRange<Double>]
        var id: Double { stays.lowerBound }
    }

    var pauses: [ClosedRange<Double>] = []
    var fillers: [ClosedRange<Double>] = []
    var again: [Again] = []

    /// Where something is said or shown that stays, and where the cuts are: so no crumb is left between them.
    private var kept: [ClosedRange<Double>] = [], cuts: [Double] = []
    /// Only here something may go. nil: everywhere.
    private var inside: [ClosedRange<Double>]?
    static func == (a: Self, b: Self) -> Bool { a.pauses == b.pauses && a.fillers == b.fillers && a.again == b.again }

    /// Sounds between words that are never a word.
    static let ums: Set<String> = ["ehm", "ehmm", "ehh", "eh", "hmm", "hm", "mhm", "ee", "eee", "éé", "ééé", "um", "umm", "uh", "uhh", "uhm", "erm", "äh", "ähm", "euh"]
    static func isUm(_ s: String) -> Bool { ums.contains(s.lowercased().trimmingCharacters(in: .punctuationCharacters)) }

    /// `end`: how long the video is. `pause`: only longer ones, `keep` seconds stay of each. `repeats`: whether to look for
    /// sentences said again (it takes the longest). `cuts`: where one clip ends and another starts, a sentence never goes
    /// on over that. `shots`: where a shot plays that nobody talks in, or whose words aren't written down. It isn't a pause.
    static func find(_ w: [CaptionWord], end: Double, cuts: [Double] = [], shots: [ClosedRange<Double>] = [], pause: Double = 1, keep: Double = 0.25, repeats: Bool = true) -> Cleaning {
        var out = Cleaning()
        guard !w.isEmpty else { return out }
        out.pauses = pauses(w, longer: pause, keep: keep).flatMap { r in r.leaving(shots).filter { $0 == r || $0.long > pause } }
        out.kept = Self.kept(w, shots)
        out.cuts = cuts.sorted() + [end]
        out.fillers = w.indices.filter { isUm(w[$0].text) }.map { stretch(w, $0...$0, end: end) }
        if repeats { out.again = again(w, end: end, cuts: cuts) }
        return out
    }

    static func pauses(_ w: [CaptionWord], longer: Double, keep: Double = 0.25) -> [ClosedRange<Double>] {
        guard w.count > 1 else { return [] }
        return zip(w, w.dropFirst()).compactMap { a, b in
            let from = a.end + keep / 2, to = b.start - keep / 2
            return b.start - a.end > longer && to > from ? from...to : nil
        }
    }

    /// Words with the silence that belongs to them: from the middle of the pause before to the middle of the pause after,
    /// but never far from the words.
    static func stretch(_ w: [CaptionWord], _ r: ClosedRange<Int>, end: Double) -> ClosedRange<Double> {
        let a = w[r.lowerBound].start, b = w[r.upperBound].end
        let from = r.lowerBound > 0 ? max(a - 0.12, (w[r.lowerBound - 1].end + a) / 2) : max(0, a - 0.12)
        let to = r.upperBound + 1 < w.count ? min(max(b, (b + w[r.upperBound + 1].start) / 2), w[r.upperBound + 1].start) : min(end, b + 0.25)
        return min(from, a)...max(to, b)
    }

    /// Two tries at a sentence belong together when they are at most this far from each other. The same words ten minutes
    /// later are a sentence of their own.
    static let near = 45.0

    /// People say a sentence again until they like it, so the last whole one stays.
    static func again(_ w: [CaptionWord], end: Double, cuts: [Double] = []) -> [Again] {
        // every clip is read by itself, with the number of its first word
        var parts: [[Spoken.Word]] = [[]], first = [0], next = cuts.sorted()[...]
        for (k, x) in w.enumerated() {
            var new = false
            while let c = next.first, c <= (x.start + x.end) / 2 { next.removeFirst(); new = true }
            if new, !parts[parts.count - 1].isEmpty { parts.append([]); first.append(k) }
            parts[parts.count - 1].append(Spoken.Word(text: x.text, from: x.start, to: x.end))
        }
        let groups = Takes.find(parts).map { g in
            g.map { t in
                let by = first[t.file]
                return Takes.Take(file: 0, words: (t.words.lowerBound + by)..<(t.words.upperBound + by), part: t.part)
            }
        }
        var out: [Again] = []
        for g in groups {
            var chain: [Takes.Take] = []
            func close() {
                defer { chain = [] }
                guard chain.count > 1 else { return }
                let whole = chain.map(\.part).max() ?? 1
                guard let k = chain.lastIndex(where: { $0.part >= min(0.85, whole) }) else { return }
                let best = chain[k].words, goes = chain.indices.filter { $0 != k }.map { stretch(w, chain[$0].words.lowerBound...(chain[$0].words.upperBound - 1), end: end) }
                let text = w[best].map(\.text).joined(separator: " ")
                out.append(Again(text: text, stays: w[best.lowerBound].start...w[best.upperBound - 1].end, goes: goes))
            }
            for t in g.sorted(by: { $0.words.lowerBound < $1.words.lowerBound }) {
                if let l = chain.last, w[t.words.lowerBound].start - w[l.words.upperBound - 1].end > near { close() }
                chain.append(t)
            }
            close()
        }
        return out.sorted { $0.stays.lowerBound < $1.stays.lowerBound }
    }

    /// Only what lies in these stretches of the timeline. A pause over an edge goes as far as the edge, an "um" or a
    /// sentence belongs to the side most of it is on.
    func only(in some: [ClosedRange<Double>]) -> Cleaning {
        func inside(_ r: ClosedRange<Double>) -> Bool { let m = (r.lowerBound + r.upperBound) / 2; return some.contains { $0.contains(m) } }
        var out = self
        out.inside = some
        out.pauses = pauses.flatMap { $0.within(some) }.filter { $0.long >= 0.1 }
        out.fillers = fillers.filter(inside)
        out.again = again.compactMap { a in
            var n = a
            n.goes = a.goes.filter(inside)
            return n.goes.isEmpty ? nil : n
        }
        return out
    }

    /// Everything that goes, as stretches that don't touch. What is said in a sentence that stays never goes with one that
    /// doesn't.
    func all(pauses p: Bool = true, fillers f: Bool = true, again a: Bool = true, except: Set<Double> = []) -> [ClosedRange<Double>] {
        let some = (p ? pauses : []) + (f ? fillers : []) + (a ? again.filter { !except.contains($0.id) }.flatMap(\.goes) : [])
        return Self.crumbless(some, kept: kept, cuts: cuts, inside: inside)
    }

    static func kept(_ w: [CaptionWord], _ shots: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        let said = w.map { $0.start...max($0.start, $0.end) }
        return shots.isEmpty ? said : (said + shots).sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The stretches that go, with what would only flash after they went: a piece shorter than this without a word in it,
    /// between two of them or between one of them and a cut.
    static let crumb = 0.6
    static func crumbless(_ list: [ClosedRange<Double>], kept: [ClosedRange<Double>], cuts: [Double], inside: [ClosedRange<Double>]? = nil) -> [ClosedRange<Double>] {
        /// The end of what stays before `t`, and the start of what stays after it.
        func before(_ t: Double) -> Double {
            var a = 0, b = kept.count
            while a < b { let m = (a + b) / 2; if kept[m].lowerBound < t - 0.001 { a = m + 1 } else { b = m } }
            return a > 0 ? kept[a - 1].upperBound : -1
        }
        func after(_ t: Double) -> Double {
            var a = 0, b = kept.count
            while a < b { let m = (a + b) / 2; if kept[m].upperBound < t + 0.001 { a = m + 1 } else { b = m } }
            return a < kept.count ? kept[a].lowerBound : .infinity
        }
        func may(_ t: Double) -> Bool { inside.map { $0.contains { t >= $0.lowerBound - 0.001 && t <= $0.upperBound + 0.001 } } ?? true }
        var out: [ClosedRange<Double>] = []
        for r in merged(list) {
            var a = r.lowerBound, b = r.upperBound
            if let c = cuts.last(where: { $0 < a }), a - c < crumb, before(a) <= c + 0.02, may(c) { a = c }
            if let c = cuts.first(where: { $0 > b }), c - b < crumb, after(b) >= c - 0.02, may(c) { b = c }
            if let l = out.last, a - l.upperBound < crumb, before(a) <= l.upperBound + 0.02 { out[out.count - 1] = l.lowerBound...max(l.upperBound, b) } else { out.append(a...b) }
        }
        return out
    }

    static func merged(_ list: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for r in list.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            // (a crumb between two cuts would only flash)
            if let l = out.last, r.lowerBound - l.upperBound < 0.08 { out[out.count - 1] = l.lowerBound...max(l.upperBound, r.upperBound) } else { out.append(r) }
        }
        return out
    }
    static func length(_ list: [ClosedRange<Double>]) -> Double { list.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
}

extension ClosedRange where Bound == Double {
    /// What is left of it when these go.
    func leaving(_ some: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = [], a = lowerBound
        for r in some.sorted(by: { $0.lowerBound < $1.lowerBound }) where r.upperBound > lowerBound && r.lowerBound < upperBound {
            if r.lowerBound > a { out.append(a...r.lowerBound) }
            a = Swift.max(a, r.upperBound)
        }
        if a < upperBound { out.append(a...upperBound) }
        return out
    }
}
