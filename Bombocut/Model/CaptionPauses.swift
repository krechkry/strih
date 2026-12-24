import Foundation

// Pauses that go out by how loud the sound is (Remove silence).

extension Captions {
    /// Before pauses go out by how loud the sound is: a word written down a little early starts in the silence before it.
    /// It is still said after the cut, so it starts there and its line keeps it.
    mutating func startAfter(_ holes: [ClosedRange<Double>]) {
        func late(_ w: CaptionWord) -> CaptionWord {
            guard let h = holes.first(where: { w.start >= $0.lowerBound && w.start < $0.upperBound && w.end > $0.upperBound + 0.05 }) else { return w }
            var n = w
            n.start = h.upperBound + 0.001
            return n
        }
        words = words.map(late)
        for k in cues.indices { cues[k].words = cues[k].words.map(late) }
    }
}

extension Project {
    /// The pauses of a clip (seconds from the start of its footage) as stretches of the timeline.
    func timeline(_ pauses: [ClosedRange<Double>], of c: Clip) -> [ClosedRange<Double>] {
        guard let k = clips.firstIndex(where: { $0.id == c.id }) else { return [] }
        let start = clipStarts[k], rt = c.retime
        return pauses.map { p in
            let a = start + rt.local(atSource: c.inPoint + p.lowerBound), b = start + rt.local(atSource: c.inPoint + p.upperBound)
            return a...max(a, b)
        }
    }
}
