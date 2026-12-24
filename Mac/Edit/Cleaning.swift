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

    /// Sounds between words that are never a word.
    static let ums: Set<String> = ["ehm", "ehmm", "ehh", "eh", "hmm", "hm", "mhm", "ee", "eee", "éé", "ééé", "um", "umm", "uh", "uhh", "uhm", "erm", "äh", "ähm", "euh"]
    static func isUm(_ s: String) -> Bool { ums.contains(s.lowercased().trimmingCharacters(in: .punctuationCharacters)) }

    /// `end`: how long the video is. `pause`: only longer ones, `keep` seconds stay of each. `repeats`: whether to look for
    /// sentences said again (it takes the longest). `cuts`: where one clip ends and another starts, a sentence never goes
    /// on over that.
    static func find(_ w: [CaptionWord], end: Double, cuts: [Double] = [], pause: Double = 1, keep: Double = 0.25, repeats: Bool = true) -> Cleaning {
        var out = Cleaning()
        guard !w.isEmpty else { return out }
        out.pauses = pauses(w, longer: pause, keep: keep)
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
        var out = Cleaning()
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
        return Self.merged(some)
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
