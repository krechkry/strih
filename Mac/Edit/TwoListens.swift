import Foundation

/// A short stretch of speech is listened to twice, each time from another place: the speech model now and then leaves out
/// a few words, depending on where the sound it gets begins. What one listening left out, the other one mostly has.
enum TwoListens {
    /// The stretch with some seconds around it, once from closer and once from farther away.
    static func windows(_ r: ClosedRange<Double>, of long: Double) -> [ClosedRange<Double>] {
        func around(_ a: Double, _ b: Double) -> ClosedRange<Double> { let x = max(0, r.lowerBound - a); return x...max(x, min(long, r.upperBound + b)) }
        let some = [around(4, 4), around(9, 2)]
        // (at the very start of a video both would hear the same)
        return abs(some[0].lowerBound - some[1].lowerBound) < 0.5 && abs(some[0].upperBound - some[1].upperBound) < 0.5 ? [some[0]] : some
    }

    /// Words of the first listening, and in its silent places those that only the second one has.
    static func merged(_ a: [CaptionWord], _ b: [CaptionWord]) -> [CaptionWord] {
        guard !a.isEmpty else { return b }
        var out = a
        for w in b {
            let long = max(0.05, w.end - w.start), covered = a.reduce(0.0) { $0 + max(0, min($1.end, w.end) - max($1.start, w.start)) }
            // (the same word a little beside: its middle is in another one, or the same letters are next to it)
            let m = (w.start + w.end) / 2, key = plain(w.text)
            guard covered < long * 0.3, !a.contains(where: { m > $0.start - 0.05 && m < $0.end + 0.05 || abs(($0.start + $0.end) / 2 - m) < 0.6 && plain($0.text) == key }) else { continue }
            out.append(w)
        }
        return out.sorted { $0.start < $1.start }
    }
    /// Places in a whole video where nothing was heard for a while: mostly quiet, but sometimes the model left out a
    /// sentence there, above all one in another language. The longest ones first when there are too many.
    static func holes(_ w: [CaptionWord], of long: Double, most: Int = 60) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = [], at = 0.0
        for x in w.sorted(by: { $0.start < $1.start }) {
            if x.start - at > 1.2 { out.append(at...x.start) }
            at = max(at, x.end)
        }
        if long - at > 1.2 { out.append(at...long) }
        guard out.count > most else { return out }
        return out.sorted { $0.long > $1.long }.prefix(most).sorted { $0.lowerBound < $1.lowerBound }
    }

    /// What came out of a hole when it was listened to again: a sentence counts, a single word or a guess in the music doesn't.
    static func isSpeech(_ w: [CaptionWord]) -> Bool { w.count > 1 && w.reduce(0) { $0 + ($1.confidence ?? 0.6) } / Double(w.count) > 0.5 }

    private static func plain(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .punctuationCharacters) }
}
