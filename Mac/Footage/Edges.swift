import Foundation

/// Where words really start and end, and where a cut hurts nothing. The speech model stamps words in steps of 0.08 s and
/// about 0.1 s early, the loudness of the sound every 10 ms says the rest. (Measured on speech with known word times:
/// Mac/README.md.)
enum Edges {
    static let early = 0.09
    static let step = 0.01

    /// The quiet and the loud of a file. Nil when they can't be told apart (music, a street).
    private static func range(_ l: [Float]) -> (low: Float, high: Float)? {
        let s = l.sorted()
        guard s.count > 50 else { return nil }
        let r = (s[s.count / 10], s[s.count * 9 / 10])
        return r.1 - r.0 > 12 ? r : nil
    }

    /// The words of the model with better times: moved to where they are heard, and next to a pause right to its edge.
    static func settle(_ words: [Spoken.Word], _ levels: [Float]) -> [Spoken.Word] {
        var out = words
        for k in out.indices {
            out[k].from += early
            out[k].to = max(out[k].from + 0.04, out[k].to + 0.05)
        }
        var pauses: [(from: Double, to: Double)] = []
        if let r = range(levels) {
            let limit = r.low + (r.high - r.low) * 0.35
            var since: Int?
            for k in 0...levels.count {
                if k < levels.count, levels[k] < limit { since = since ?? k; continue }
                if let a = since, k - a >= 8 { pauses.append((Double(a) * step, Double(k) * step)) }
                since = nil
            }
        }
        // The first word after a silence is sometimes stamped inside it. Nothing is heard there, but something is heard
        // before the next word begins: that is it. (Cutting the word out by its first time left it in the video.)
        for k in out.indices {
            let w = out[k], next = k + 1 < out.count ? out[k + 1] : nil
            guard let p = pauses.first(where: { long($0) && $0.from <= w.from + 0.03 && $0.to >= w.to - 0.08 && $0.to < w.to + 0.5 }), p.to < Double(levels.count) * step - 0.1, next.map({ $0.from - p.to >= 0.1 }) ?? true else { continue }
            out[k].from = p.to
            out[k].to = p.to + (w.to - w.from)
            guard let next, next.from - p.to < 0.6 else { continue }
            // the two share the sound by their length, parted where it is quietest
            let (a, b) = (Double(max(1, w.text.count)), Double(max(1, next.text.count)))
            let part = quiet(levels, near: p.to + (next.to - p.to) * a / (a + b), p.to + 0.1, max(p.to + 0.1, next.to - 0.1))
            out[k + 1].from = max(next.from, part)
            out[k].to = min(out[k].to, out[k + 1].from)
        }
        for k in out.indices {
            let w = out[k], before = k > 0 ? out[k - 1].from + 0.05 : -1, long = { (p: (from: Double, to: Double)) in p.to - p.from >= 0.15 }
            // a short pause has to be near, it may be the closed lips of a "p"
            if let p = pauses.filter({ $0.to > before && $0.to > w.from - (long($0) ? 0.15 : 0.1) && $0.to < min(w.to - 0.03, w.from + (long($0) ? 0.26 : 0.15)) }).min(by: { abs($0.to - w.from) < abs($1.to - w.from) }) {
                out[k].from = p.to
            }
        }
        for k in out.indices {
            let w = out[k], next = k + 1 < out.count ? out[k + 1].from : .infinity
            if let p = pauses.filter({ $0.from > w.from + 0.05 && $0.from < next && $0.to > w.to - 0.2 && $0.from < w.to + (long($0) ? 0.3 : 0.1) && ($0.to >= next - 0.03 || long($0)) }).min(by: { abs($0.from - w.to) < abs($1.from - w.to) }) {
                out[k].to = p.from
            } else {
                // no pause before the next word: it lasts until it
                out[k].to = next - w.to < 0.2 ? next : w.to
            }
            out[k].to = max(out[k].to, out[k].from + 0.03)
        }
        return out
    }

    private static func long(_ p: (from: Double, to: Double)) -> Bool { p.to - p.from >= 0.15 }

    /// The quietest moment near `want`, inside `lo...hi`. Where it is quiet already, `want` stays.
    static func quiet(_ levels: [Float], near want: Double, _ lo: Double, _ hi: Double) -> Double {
        let a = max(0, Int((lo / step).rounded())), b = min(levels.count - 1, Int((hi / step).rounded()))
        guard a < b else { return min(max(want, lo), max(lo, hi)) }
        func loud(_ k: Int) -> Float { levels[max(0, k - 1)...min(levels.count - 1, k + 1)].max()! }
        let w = min(max(Int((want / step).rounded()), a), b), low = (a...b).map(loud).min()!
        if loud(w) <= low + 4 { return min(max(want, lo), hi) }
        // (3 dB for a tenth of a second away)
        let best = (a...b).min { loud($0) + Float(abs($0 - w)) * 0.3 < loud($1) + Float(abs($1 - w)) * 0.3 }!
        return Double(best) * step
    }
}
