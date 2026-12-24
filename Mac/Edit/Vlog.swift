import Foundation

/// A vlog: somebody talks to the camera and that holds the video together, everything else is shown over the talk. Here
/// is only what follows from the words and the times, the window and Claude decide what of it is done.
enum Vlog {
    /// One shot, as much as is known about it.
    struct Film: Equatable, Sendable {
        var media: String
        var length: Double
        var taken: Date?
        var words: [Spoken.Word] = []
        /// Where somebody talks to the camera.
        var talk: [FootageFile.Span] = []
        /// Good moments of the picture, the best first or not.
        var good: [FootageFile.Good] = []
        var still = false

        init(media: String, length: Double, taken: Date? = nil, words: [Spoken.Word] = [], talk: [FootageFile.Span] = [], good: [FootageFile.Good] = [], still: Bool = false) {
            (self.media, self.length, self.taken, self.words, self.talk, self.good, self.still) = (media, length, taken, words, talk, good, still)
        }
    }

    /// Somebody tells something here. A word or two shouted while the camera runs isn't telling.
    static func talks(_ f: Film) -> Bool {
        guard !f.still, f.words.count >= 4, f.length > 0 else { return false }
        let said = f.words.reduce(0) { $0 + max(0, $1.to - $1.from) }
        if f.talk.reduce(0, { $0 + $1.length }) > 2 { return true }
        return f.words.count >= 12 && said / f.length > 0.12 || said / f.length > 0.25
    }

    /// The parts of a talking shot that stay: from the first word to the last one, without the walk to the camera and back
    /// to it. A long silence in the middle goes too. In seconds of the footage.
    static func spans(_ f: Film, silence: Double = 4) -> [ClosedRange<Double>] {
        guard let first = f.words.first else { return [] }
        var groups: [(a: Double, b: Double)] = [(first.from, first.to)]
        for w in f.words.dropFirst() {
            if w.from - groups[groups.count - 1].b > silence { groups.append((w.from, w.to)) } else { groups[groups.count - 1].b = max(groups[groups.count - 1].b, w.to) }
        }
        return groups.map { max(0, $0.a - 0.3)...min(f.length, max($0.b + 0.5, $0.a + 0.2)) }
    }

    /// A shot without speech, offered over the talk: this part of it at this place.
    struct Offer: Equatable, Identifiable, Sendable {
        var media: String
        var from: Double, to: Double
        /// Seconds on the timeline.
        var at: Double
        /// What is said there.
        var words: String
        var still = false
        var id: String { media }
        var length: Double { to - from }
    }

    /// Shots without speech that aren't in the video.
    static func free(_ films: [Film], in p: Project) -> [Film] {
        let used = p.mediaFiles
        return films.filter { !used.contains($0.media) && !talks($0) && ($0.still || $0.length > 1) }
    }

    /// Every shot without speech that isn't in the video yet, next to the talk filmed around the same time.
    ///
    /// The face is seen first: a shot comes at the earliest two seconds after a talk starts, and starts with a sentence.
    /// Between two of them the face comes back.
    static func offers(_ films: [Film], in p: Project, words: [CaptionWord], length: Double = 3.5) -> [Offer] {
        let by = Dictionary(films.map { ($0.media, $0) }, uniquingKeysWith: { a, _ in a }), free = free(films, in: p)
        guard !free.isEmpty else { return [] }

        /// The talk on the timeline, one stretch for every shot of it.
        struct Talk { var from: Double, to: Double, taken: Date?, next: Double }
        var talks: [Talk] = [], last: String?
        for (c, start) in zip(p.clips, p.clipStarts) {
            guard !c.isGap, !c.isOff, let f = by[c.mediaFile], Self.talks(f) else { last = nil; continue }
            if last == c.mediaFile, !talks.isEmpty { talks[talks.count - 1].to = start + c.duration } else {
                talks.append(Talk(from: start, to: start + c.duration, taken: f.taken, next: start + 2))
            }
            last = c.mediaFile
        }
        guard !talks.isEmpty else { return [] }
        // what is covered already
        let over = p.overlays.filter { $0.kind.isVideo && !$0.isOff }.map { $0.start...max($0.start, $0.end) }
        var starts: [Double] = []
        for (k, w) in words.enumerated() where k == 0 || w.start - words[k - 1].end > 0.45 || words[k - 1].text.last.map({ ".?!".contains($0) }) == true { starts.append(w.start) }

        var out: [Offer] = [], left = free
        // first everything next to the talk filmed right before it, what doesn't fit there goes further
        for pass in 0...1 {
            var rest: [Film] = []
            for f in left {
                let near = f.taken.flatMap { t in talks.lastIndex { $0.taken.map { $0 <= t } ?? false } } ?? 0
                let order = pass == 0 ? [near] : Array(near..<talks.count) + (0..<near).reversed()
                let long = f.still ? length : min(length, max(1, f.length - 0.2))
                var at: Double?
                for k in order {
                    at = place(long, &talks[k].next, talks[k].to, starts, over)
                    if at != nil { break }
                }
                guard let at else { rest.append(f); continue }
                let part = best(f, long)
                let said = words.filter { $0.start >= at - 0.05 && $0.start < at + long + 2 }.prefix(9).map(\.text).joined(separator: " ")
                out.append(Offer(media: f.media, from: part.lowerBound, to: part.upperBound, at: at, words: said, still: f.still))
            }
            left = rest
        }
        return out.sorted { $0.at < $1.at }
    }

    /// The next free place for a shot in a talk, `next` moves behind it.
    private static func place(_ long: Double, _ next: inout Double, _ end: Double, _ starts: [Double], _ over: [ClosedRange<Double>]) -> Double? {
        var t = next
        for _ in 0..<200 {
            // with a sentence, when one starts soon and there is still room after it
            if let s = starts.first(where: { $0 >= t - 0.01 }), s - t < 5, s + long <= end - 0.6 { t = s }
            guard t + long <= end - 0.6 else { return nil }
            if let o = over.first(where: { $0.lowerBound < t + long + 1.5 && $0.upperBound > t - 1.5 }) { t = o.upperBound + 1.6; continue }
            next = t + long + 2.5
            return t
        }
        return nil
    }

    /// The part of a shot worth showing: around its best measured moment, else from the middle.
    static func best(_ f: Film, _ long: Double) -> ClosedRange<Double> {
        if f.still { return 0...long }
        let long = min(long, f.length)
        let g = f.good.max { ($0.score, $0.to - $0.from) < ($1.score, $1.to - $1.from) }
        let mid = g.map { ($0.from + $0.to) / 2 } ?? f.length / 2
        let from = min(max(0, mid - long / 2), f.length - long)
        return from...(from + long)
    }
}
