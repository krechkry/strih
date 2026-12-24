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
        /// It was filmed around the time of what is said there. false: nobody knows when it was filmed.
        var near = true
        var id: String { media }
        var length: Double { to - from }
    }

    /// Shots without speech that aren't in the video.
    static func free(_ films: [Film], in p: Project) -> [Film] {
        let used = p.mediaFiles
        return films.filter { !used.contains($0.media) && !talks($0) && ($0.still || $0.length > 1) }
    }

    /// Every shot without speech that isn't in the video yet, next to the talk filmed around the same time. One with no
    /// room there isn't offered: somewhere else it would show what nobody talks about.
    ///
    /// The face is seen first: a shot comes at the earliest two seconds after a talk starts, and starts with a sentence.
    /// Between two of them the face comes back.
    static func offers(_ films: [Film], in p: Project, words: [CaptionWord], length: Double = 3.5) -> [Offer] {
        let by = Dictionary(films.map { ($0.media, $0) }, uniquingKeysWith: { a, _ in a }), free = free(films, in: p)
        guard !free.isEmpty else { return [] }

        /// The talk on the timeline, one stretch for every shot of it.
        struct Talk { var from: Double, to: Double, taken: Date?, long: Double, next: Double }
        var talks: [Talk] = [], last: String?
        for (c, start) in zip(p.clips, p.clipStarts) {
            guard !c.isGap, !c.isOff, let f = by[c.mediaFile], Self.talks(f) else { last = nil; continue }
            if last == c.mediaFile, !talks.isEmpty { talks[talks.count - 1].to = start + c.duration } else {
                talks.append(Talk(from: start, to: start + c.duration, taken: f.taken, long: f.length, next: start + 2))
            }
            last = c.mediaFile
        }
        guard !talks.isEmpty else { return [] }
        // what is covered already
        let over = p.overlays.filter { $0.kind.isVideo && !$0.isOff }.map { $0.start...max($0.start, $0.end) }
        var starts: [Double] = []
        for (k, w) in words.enumerated() where k == 0 || w.start - words[k - 1].end > 0.45 || words[k - 1].text.last.map({ ".?!".contains($0) }) == true { starts.append(w.start) }

        /// The talk filmed right before it and the one right after, the closer one first. Without a time all of them.
        func around(_ f: Film) -> [Int] {
            guard let t = f.taken, talks.contains(where: { $0.taken != nil }) else { return Array(talks.indices) }
            func far(_ k: Int) -> Double {
                let a = talks[k].taken!, b = a + talks[k].long
                return t < a ? a.timeIntervalSince(t) : max(0, t.timeIntervalSince(b))
            }
            let timed = talks.indices.filter { talks[$0].taken != nil }
            let before = timed.compactMap { talks[$0].taken! <= t ? talks[$0].taken : nil }.max(), after = timed.compactMap { talks[$0].taken! > t ? talks[$0].taken : nil }.min()
            return timed.filter { talks[$0].taken == before || talks[$0].taken == after }.sorted { (far($0), $0) < (far($1), $1) }
        }

        var out: [Offer] = []
        // (those with a time choose first, the others take what is left)
        for f in free.filter({ $0.taken != nil }) + free.filter({ $0.taken == nil }) {
            let long = f.still ? length : min(length, max(1, f.length - 0.2))
            var at: Double?
            for k in around(f) {
                at = place(long, &talks[k].next, talks[k].to, starts, over)
                if at != nil { break }
            }
            guard let at else { continue }
            let part = best(f, long)
            let said = words.filter { $0.start >= at - 0.05 && $0.start < at + long + 2 }.prefix(9).map(\.text).joined(separator: " ")
            let near = f.taken != nil && talks.contains { $0.taken != nil }
            out.append(Offer(media: f.media, from: part.lowerBound, to: part.upperBound, at: at, words: said, still: f.still, near: near))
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

extension Project {
    /// Clips of the main track nothing of the written words is heard in: a shot somebody put between the talk, or somebody
    /// talking whose words aren't written down yet (`untold`). A silent piece of a talk isn't one, that is a pause.
    func wordless(_ words: [CaptionWord], film: (String) -> Vlog.Film?) -> [(id: UUID, at: ClosedRange<Double>, untold: Bool)] {
        // (in a podcast with more cameras the words come from the microphones)
        guard !isRigged else { return [] }
        let said = words.map { ($0.start + $0.end) / 2 }.sorted()
        var quiet: [(clip: Clip, at: ClosedRange<Double>)] = [], written: Set<String> = []
        for (c, start) in zip(clips, clipStarts) where !c.isGap && !c.isOff {
            let end = start + c.duration
            var a = 0, b = said.count
            while a < b { let m = (a + b) / 2; if said[m] < start { a = m + 1 } else { b = m } }
            if a < said.count, said[a] < end { written.insert(c.mediaFile) } else { quiet.append((c, start...end)) }
        }
        return quiet.compactMap { c, at in
            guard let f = film(c.mediaFile) else { return (c.id, at, false) }
            let talks = Vlog.talks(f), here = f.words.contains { $0.from >= c.inPoint && $0.to <= c.outPoint }
            if !here, talks || written.contains(c.mediaFile) { return nil }
            return (c.id, at, talks && here && c.volume > 0.01)
        }
    }

    /// Where the picture of the main track goes on with other footage.
    var shotStarts: [Double] {
        zip(clips.indices, clipStarts).compactMap { k, t in k > 0 && clips[k].mediaFile != clips[k - 1].mediaFile ? t : nil }
    }

    /// Shots over the talk that would be left without what they were shown to, once these stretches go.
    func leftAlone(_ goes: [ClosedRange<Double>]) -> Set<UUID> {
        let kinds = sorts().of, lanes = overlayLanes
        let alone = overlays.filter { o in
            guard o.kind.isVideo, kinds[o.id] == .pictures, !lockedLane(lanes[o.id] ?? 2), o.duration > 0 else { return false }
            let lost = (o.start...max(o.start, o.end)).within(goes).reduce(0) { $0 + $1.long }
            return lost > 0.05 && (lost >= o.duration / 2 || o.duration - lost < 1)
        }
        return Set(alone.map(\.id))
    }
}
