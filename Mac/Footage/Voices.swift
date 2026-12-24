import Accelerate
import Foundation

/// Who speaks when in one file: voice 1, voice 2. The app knows no people, only that these words are said by the same
/// voice as those. Where it can't tell, or two talk at once, it says so.
struct FileVoices: Codable, Equatable, Sendable {
    /// One of them speaks. Two turns over each other: two talk at once.
    struct Turn: Codable, Equatable, Sendable {
        var voice: Int
        var from: Double, to: Double
        var sure: Bool
        var length: Double { to - from }
    }

    struct Voice: Codable, Equatable, Sendable {
        /// What it sounds like (256 numbers), to know it again in another file. Stays on this Mac.
        var print: [Float]
        /// How long it surely speaks here.
        var seconds: Double
    }

    /// Goes up when voices are told apart in another way.
    static let now = 1
    var version = Self.now
    var turns: [Turn] = []
    var voices: [Voice] = []
    /// Why it couldn't be done.
    var trouble: String?

    enum Who: Hashable, Sendable {
        case one(Int)
        /// It can't tell (the nearest guess, when there is one).
        case unsure(Int?)
        case both([Int])
    }

    /// Whose word it is. Times of words are off by a few frames, so a word right beside a turn belongs to it.
    func who(_ from: Double, _ to: Double) -> Who { who(from, to, turns[...]) }

    private func who(_ from: Double, _ to: Double, _ turns: ArraySlice<Turn>) -> Who {
        let middle = (from + to) / 2
        var here: [Int: Bool] = [:], near: (gap: Double, turn: Turn)?
        for t in turns {
            if t.from > to + 0.5 { break }
            let shared = min(to, t.to) - max(from, t.from)
            if (middle >= t.from && middle <= t.to) || shared > (to - from) * 0.4 { here[t.voice] = here[t.voice] == true || t.sure } else {
                let gap = max(t.from - middle, middle - t.to)
                if gap < (to - from) / 2 + 0.4, gap < near?.gap ?? .infinity { near = (gap, t) }
            }
        }
        if here.count > 1 { return .both(here.keys.sorted()) }
        if let (v, sure) = here.first { return sure ? .one(v) : .unsure(v) }
        guard let near else { return .unsure(nil) }
        return near.turn.sure ? .one(near.turn.voice) : .unsure(near.turn.voice)
    }

    struct Run: Equatable, Sendable { var words: Range<Int>, who: Who }

    /// Words in a row that one voice says.
    func runs(_ words: [Spoken.Word]) -> [Run] {
        var start = 0
        return Self.runs(words.map { w in
            // (what ended long before this word)
            while start < turns.count, turns[start].to < w.from - 2 { start += 1 }
            return (w.from, w.to, who(w.from, w.to, turns[start...]))
        })
    }

    /// The same when it is known whose every word is. A short "yes" of somebody else over a sentence doesn't break it.
    static func runs(_ words: [(from: Double, to: Double, who: Who)]) -> [Run] {
        var out: [Run] = []
        for (k, w) in words.enumerated() {
            if out.last?.who == w.who { out[out.count - 1].words = out[out.count - 1].words.lowerBound..<(k + 1) } else { out.append(Run(words: k..<(k + 1), who: w.who)) }
        }
        func length(_ r: Run) -> Double { words[r.words.upperBound - 1].to - words[r.words.lowerBound].from }
        var k = 1
        while k + 1 < out.count {
            let (a, b, c) = (out[k - 1], out[k], out[k + 1])
            var small = false
            if a.who == c.who, case .one(let v) = a.who, length(b) < 1 {
                switch b.who {
                case .one: small = false
                case .unsure(let g): small = g == nil || g == v
                case .both(let l): small = l.contains(v)
                }
            }
            guard small else { k += 1; continue }
            out[k - 1].words = a.words.lowerBound..<c.words.upperBound
            out.removeSubrange(k...(k + 1))
        }
        return out
    }
}

/// Finds which turns belong to one voice, by what each of them sounds like. The model that hears turns decides about ten
/// seconds at a time and gives short ones to whoever speaks around them: here every turn is compared with every voice of
/// the whole file. Measured (docs/mac-native.md): time given to the wrong voice fell from 3.5 to 0.4 percent in Czech
/// interviews, and somebody who asks two short questions is no longer lost.
enum VoiceSorting {
    struct Heard: Sendable {
        var from: Double, to: Double
        var print: [Float]
        var length: Double { to - from }
    }

    /// Prints of the same voice are at least this much alike, those of two people less (0.60 at most in 5000 pairs).
    static let same: Float = 0.65

    private final class Turn {
        let from: Double, to: Double, print: [Float]
        /// How much of it somebody else talks too.
        var over = 0.0
        var voice: Int?
        var length: Double { to - from }
        init(_ h: Heard) { (from, to, print) = (h.from, h.to, VoiceSorting.unit(h.print)) }
    }

    static func unit(_ v: [Float]) -> [Float] {
        let n = vDSP.sumOfSquares(v).squareRoot()
        return n > 1e-9 ? vDSP.divide(v, n) : v
    }
    static func like(_ a: [Float], _ b: [Float]) -> Float { a.count == b.count && !a.isEmpty ? vDSP.dot(a, b) : 0 }

    /// The sum of prints, a long turn says more than a short one.
    private static func sum(_ l: [Turn]) -> [Float] {
        var s = [Float](repeating: 0, count: l.first?.print.count ?? 0)
        for t in l { s = vDSP.add(s, vDSP.multiply(Float(min(t.length, 10)), t.print)) }
        return s
    }

    /// What every voice sounds like: from its turns without another voice over them, the longer ones when there are some.
    private static func centres(_ clean: [Turn]) -> [Int: [Float]] {
        Dictionary(grouping: clean.filter { $0.voice != nil }, by: { $0.voice! }).mapValues { l in
            let long = l.filter { $0.length >= 1.5 }
            return unit(sum(long.isEmpty ? Array(l.prefix(3)) : long))
        }
    }

    private static func nearest(_ t: Turn, _ c: [Int: [Float]]) -> (voice: Int, own: Float, other: Float)? {
        let l = c.map { (voice: $0.key, like: like(t.print, $0.value)) }.sorted { ($0.like, $1.voice) > ($1.like, $0.voice) }
        // (nobody else here: how much a stranger would be like it)
        return l.first.map { ($0.voice, $0.like, l.count > 1 ? l[1].like : 0.1) }
    }

    static func sort(_ heard: [Heard]) -> FileVoices {
        let all = heard.filter { $0.length > 0 && !$0.print.isEmpty }.sorted { $0.from < $1.from }.map(Turn.init)
        guard !all.isEmpty else { return FileVoices() }
        for (k, t) in all.enumerated() {
            for u in all[(k + 1)...] {
                if u.from >= t.to { break }
                let shared = min(t.to, u.to) - u.from
                t.over += shared / max(0.01, t.length)
                u.over += shared / max(0.01, u.length)
            }
        }
        var clean = all.filter { $0.over < 0.2 }.sorted { $0.length > $1.length }
        if clean.isEmpty { clean = all.sorted { $0.length > $1.length } }
        var solid = clean.filter { $0.length >= 1 }
        if solid.isEmpty { solid = Array(clean.prefix(1)) }

        first(solid)
        settle(solid, clean)
        strongest(solid, clean)
        return result(all, centres(clean))
    }

    /// From the longest turn down: each joins the voice it is like, or is a new one. A short one says less, so it may
    /// differ more.
    private static func first(_ solid: [Turn]) {
        var sums: [[Float]] = []
        for t in solid {
            let need: Float = t.length >= 4 ? 0.58 : t.length >= 2 ? 0.50 : 0.42
            let l = sums.map { like(t.print, unit($0)) }, best = l.indices.max { l[$0] < l[$1] }
            let k: Int
            if let best, l[best] >= need { k = best } else { k = sums.count; sums.append([Float](repeating: 0, count: t.print.count)) }
            sums[k] = vDSP.add(sums[k], vDSP.multiply(Float(min(t.length, 10)), t.print))
            t.voice = k
        }
    }

    /// Two voices that are one become one, and every turn goes to the voice it is most like, until nothing moves.
    private static func settle(_ solid: [Turn], _ clean: [Turn]) {
        for _ in 0..<6 {
            var c = centres(clean)
            while let p = alike(c), p.like >= 0.6 {
                for t in clean where t.voice == p.b { t.voice = p.a }
                c = centres(clean)
            }
            var moved = false
            for t in solid { if let n = nearest(t, c), n.voice != t.voice { t.voice = n.voice; moved = true } }
            if !moved { break }
        }
    }

    private static func alike(_ c: [Int: [Float]]) -> (like: Float, a: Int, b: Int)? {
        let k = c.keys.sorted()
        var best: (like: Float, a: Int, b: Int)?
        for (i, a) in k.enumerated() { for b in k[(i + 1)...] { let l = like(c[a]!, c[b]!); if l > best?.like ?? -1 { best = (l, a, b) } } }
        return best
    }

    /// A voice needs a few seconds of its own that sound alike: laughter and scraps of words are nobody new.
    private static func strongest(_ solid: [Turn], _ clean: [Turn]) {
        while true {
            let c = centres(clean)
            guard c.count > 1 else { return }
            var weak: (voice: Int, time: Double)?
            for v in c.keys.sorted() {
                let mine = solid.filter { $0.voice == v }, time = mine.filter { $0.length >= 1.2 }.reduce(0) { $0 + $1.length }
                if time >= 2.5, holds(mine) { continue }
                if time < weak?.time ?? .infinity { weak = (v, time) }
            }
            guard let weak else { return }
            let rest = c.filter { $0.key != weak.voice }
            for t in clean where t.voice == weak.voice { t.voice = nearest(t, rest)?.voice }
        }
    }

    /// Its turns are like each other.
    private static func holds(_ l: [Turn]) -> Bool {
        guard l.count > 1 else { return true }
        let whole = sum(l), time = l.reduce(0) { $0 + $1.length }
        var fit = 0.0
        for t in l {
            let rest = vDSP.subtract(whole, vDSP.multiply(Float(min(t.length, 10)), t.print))
            fit += Double(like(t.print, unit(rest))) * t.length
        }
        return fit / max(0.01, time) >= 0.55
    }

    /// Every turn to the voice it is most like. When another voice is nearly as much alike, it isn't sure.
    private static func result(_ all: [Turn], _ c: [Int: [Float]]) -> FileVoices {
        var number: [Int: Int] = [:], turns: [FileVoices.Turn] = []
        for t in all {
            guard let n = nearest(t, c) else { continue }
            let sure = n.own - n.other >= 0.2 && n.own >= 0.25 && t.over <= 0.5
            if number[n.voice] == nil { number[n.voice] = number.count }
            let v = number[n.voice]!
            // (the same voice goes on)
            if let k = turns.lastIndex(where: { $0.voice == v }), t.from - turns[k].to < 0.05, turns[k].sure == sure || t.to <= turns[k].to {
                turns[k].to = max(turns[k].to, t.to)
                turns[k].sure = turns[k].sure || sure
            } else { turns.append(.init(voice: v, from: r(t.from), to: r(t.to), sure: sure)) }
        }
        var out = FileVoices(turns: turns.sorted { ($0.from, $0.to) < ($1.from, $1.to) })
        out.voices = number.sorted { $0.value < $1.value }.map { x in
            let time = out.turns.filter { $0.voice == x.value && $0.sure }.reduce(0) { $0 + $1.length }
            return .init(print: (c[x.key] ?? []).map { ($0 * 10_000).rounded() / 10_000 }, seconds: r(time))
        }
        return out
    }

    private static func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}
