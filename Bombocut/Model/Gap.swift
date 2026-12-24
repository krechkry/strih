import Foundation

// The timeline may begin and end with a text, picture, video or GIF (iOS 1.6 05, Krystof 2026-12-24: "měli bychom mít
// možnost moct začít a končit timeline např. overlay, text i gif").
//
// The clips of the main track still follow one another. Where nothing is on it there is a clip of its own, a gap: switched
// off, with no file behind it, so it shows the project's background and is silent. The Mac app writes the same thing
// (Mac/Edit/ProjectDoc.swift, Mac/App/Cuts.swift), so a project goes there and back.
//
// On the phone gaps look after themselves (`settleGaps`): a layer pulled in front of the first clip or past the last one
// opens one, the video begins and ends where that layer does, and an empty place nothing shows over any more closes.
// Cutting the clips never makes one, and a project without gaps is as long as it always was, however far its layers or
// music reach past the last clip.

extension Clip {
    /// The name a gap has instead of a media file.
    static let gapFile = "gap"
    /// How long a gap can be at most (seconds).
    static let gapLength = 36_000.0

    var isGap: Bool { mediaFile == Self.gapFile }

    static func gap(_ length: Double) -> Clip {
        var c = Clip(mediaFile: gapFile, sourceDuration: gapLength)
        c.outPoint = min(max(0, length), gapLength)
        c.disabled = true
        c.still = true
        c.volume = 0
        return c
    }

    /// The gap lasting `length` timeline seconds (its Stack's speed counts).
    fileprivate mutating func setGap(_ length: Double) {
        outPoint = min(inPoint + max(0, length) * rate, max(sourceDuration, inPoint))
    }
}

extension Overlay {
    /// There is something to see while it runs, so the video may begin and end with it. An adjustment layer only changes
    /// what is under it. A switched-off layer keeps its place, like a switched-off clip.
    var holdsVideo: Bool { !isAdjustment }
}

extension Project {
    /// Shorter than this, an empty place is closed (half a frame at 60 fps).
    static let gapMin = 1.0 / 120

    #if !BOMBO_NATIVE_MAC
    /// The clips of the main track without the gaps. (On the Mac clips are on every track: `Project.footage` in Tracks.)
    var footage: [Clip] { clips.filter { !$0.isGap } }
    #endif
    var hasFootage: Bool { clips.contains { !$0.isGap } }
    var hasGaps: Bool { clips.contains(where: \.isGap) }

    /// A cut between clip k and k + 1 where a transition can go (not next to a gap).
    func isCut(_ k: Int) -> Bool {
        k >= 0 && k + 1 < clips.count && !clips[k].isGap && !clips[k + 1].isGap
    }

    /// Where the first layer that shows something begins and the last one ends, nil without any.
    private var layersSpan: (start: Double, end: Double)? {
        let some = overlays.filter(\.holdsVideo)
        guard let a = some.map(\.start).min(), let b = some.map(\.end).max() else { return nil }
        return (a, b)
    }

    /// Something shows over this stretch of the timeline (more than a sliver of it).
    private func covered(_ from: Double, _ to: Double) -> Bool {
        overlays.contains { $0.holdsVideo && min($0.end, to) - max($0.start, from) > Self.gapMin }
    }

    /// Everything that lies on the timeline moved by `f` (old time to new time): layers, sounds, captions and the part
    /// to export. Clips and gaps are the caller's.
    private mutating func moveTimes(_ f: (Double) -> Double) {
        for i in overlays.indices { overlays[i].start = f(overlays[i].start) }
        for i in audio.indices { audio[i].start = f(audio[i].start) }
        for k in captionTracks.indices {
            for i in captionTracks[k].words.indices {
                captionTracks[k].words[i].start = f(captionTracks[k].words[i].start)
                captionTracks[k].words[i].end = f(captionTracks[k].words[i].end)
            }
            for i in captionTracks[k].cues.indices {
                captionTracks[k].cues[i].start = f(captionTracks[k].cues[i].start)
                captionTracks[k].cues[i].end = f(captionTracks[k].cues[i].end)
                for w in captionTracks[k].cues[i].words.indices {
                    captionTracks[k].cues[i].words[w].start = f(captionTracks[k].cues[i].words[w].start)
                    captionTracks[k].cues[i].words[w].end = f(captionTracks[k].cues[i].words[w].end)
                }
            }
            captionTracks[k].cues.removeAll { $0.end - $0.start < 0.04 }   // it was said over a place that is gone
            captionTracks[k].cuts = captionTracks[k].cuts?.map(f)
        }
        if var r = exportRange {
            r.start = f(r.start)
            r.end = f(r.end)
            exportRange = r.length >= ExportRange.minLength ? r : nil
        }
    }

    /// `d` seconds of nothing in front of everything: what was on the timeline moves on, together.
    mutating func openHead(_ d: Double) {
        guard d > Self.gapMin else { return }
        if clips.first?.isGap == true { clips[0].setGap(clips[0].duration + d) } else { clips.insert(.gap(d), at: 0) }
        moveTimes { $0 + d }
        tempo?.offset += d
        // a Stack that begins with the gap starts earlier than its clips now: its keyframes stay with them
        if let k = stacks.firstIndex(where: { $0.clipIDs.contains(clips[0].id) }) { stacks[k].shiftTime(d) }
    }

    /// Takes `d` seconds out of the gap at index `k` (all of it: the gap closes). What comes after moves up, what lies
    /// over the gap stays as close as it can: over what follows it, or, at the very end of the video, over the end of
    /// what comes before.
    mutating func shortenGap(at k: Int, by d: Double) {
        guard clips.indices.contains(k), clips[k].isGap else { return }
        let length = clips[k].duration, from = clipStarts[k]
        var d = min(d, length)
        guard d > 1e-9 else { return }
        if length - d < Self.gapMin { d = length }
        let last = k > 0 && k == clips.count - 1
        if let s = stacks.firstIndex(where: { $0.clipIDs.contains(clips[k].id) }), stackRange(stacks[s])?.lowerBound == k {
            stacks[s].shiftTime(-d)
        }
        if d == length {
            // a transition into the clip after it has nothing to come from
            if k + 1 < clips.count { clips[k + 1].cut = nil }
            clips.remove(at: k)
        } else {
            clips[k].setGap(length - d)
        }
        if k == 0 { tempo?.offset -= d }
        moveTimes { t in
            if t < from + 1e-9 { return t }
            return max(last ? 0 : from, t - d)
        }
    }

    /// Closes a gap someone picked.
    mutating func closeGap(_ id: UUID) {
        guard let k = clips.firstIndex(where: { $0.id == id && $0.isGap }) else { return }
        shortenGap(at: k, by: clips[k].duration)
    }

    /// The video lasts until `to`: nothing on the main track there.
    private mutating func lasts(until to: Double) {
        let d = to - duration
        guard d > Self.gapMin else { return }
        if let g = clips.indices.last, clips[g].isGap { clips[g].setGap(clips[g].duration + d) } else { clips.append(.gap(d)) }
    }

    /// Keeps the gaps right after an edit (`old`: the project before it). Returns how far everything moved in time
    /// (the playhead goes along).
    ///
    /// - A layer pulled in front of the start: a gap opens there and everything else moves on.
    /// - The start or the end of the video was held by a layer: it follows that layer, both ways, and the gap goes with
    ///   the last layer over it. An empty place nobody held (made on the Mac) stays as it is.
    /// - A layer put or stretched past the end: the video lasts until it ends. Only when that layer was edited: a layer
    ///   left hanging over by a trim of the last clip changes nothing.
    @discardableResult
    mutating func settleGaps(from old: Project) -> Double {
        guard hasGaps || old.hasGaps || overlays.contains(where: { $0.holdsVideo && ($0.start < 0 || $0.end > duration) }) else { return 0 }
        var shift = 0.0

        // no transition into or out of nothing: without its overlap what comes after sits later
        if clips.indices.dropFirst().contains(where: { clips[$0].cut != nil && !isCut($0 - 1) }) {
            let overlapped = self
            for k in clips.indices.dropFirst() where !isCut(k - 1) { clips[k].cut = nil }
            follow(from: overlapped)
        }

        // the layers whose end was put past the end of the video here, not left there by an edit of the clips
        // (a copy or a half of a layer that hung over already is not a new one)
        let was = Dictionary(old.overlays.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let clipsStayed = old.timingKey == timingKey
        let stretched = Set(overlays.filter { o in
            guard o.holdsVideo else { return false }
            if let b = was[o.id] { return clipsStayed && abs(b.end - o.end) > 1e-6 }
            return !old.overlays.contains { abs($0.end - o.end) < 1e-6 }
        }.map(\.id))
        // the video began with a layer over an empty place
        let headHeld = old.clips.first?.isGap == true && (old.layersSpan?.start ?? 1) < Self.gapMin

        // nothing but layers: the video is as long as they are, from the first one on
        if !hasFootage, !old.hasFootage, hasGaps, headHeld, clips.count == 1 {
            guard let span = layersSpan else { clips = []; return 0 }
            if abs(span.start) > Self.gapMin { moveTimes { max(0, $0 - span.start) } }
            clips[0].setGap(span.end - span.start)
            return -span.start
        }

        // 1. in front of the start
        if let first = overlays.filter(\.holdsVideo).map(\.start).min(), first < 0 {
            if -first > Self.gapMin {
                openHead(-first)
                shift -= first
            }
            for i in overlays.indices where overlays[i].start < 0 { overlays[i].start = 0 }
        } else if headHeld, let g = clips.first, g.id == old.clips.first?.id {
            // 2. the layer that held the start moved on, or went
            let d = min(layersSpan?.start ?? .infinity, g.duration)
            if d > Self.gapMin {
                shortenGap(at: 0, by: d)
                shift -= d
            }
        }

        // 3. gaps between the clips (a clip was put in front of a title): only while something shows over them
        let oldStarts = old.clipStarts
        for (k, g) in old.clips.enumerated() where g.isGap && old.covered(oldStarts[k], oldStarts[k] + g.duration) {
            guard let i = clips.firstIndex(where: { $0.id == g.id }), i > 0, i < clips.count - 1 else { continue }
            let from = clipStarts[i]
            if !covered(from, from + clips[i].duration) { shortenGap(at: i, by: clips[i].duration) }
        }

        // 4. the end
        if let g = clips.last, g.isGap, let before = old.clips.last, before.isGap, before.id == g.id,
           let held = old.layersSpan, abs(held.end - old.duration) < 0.02 {
            let from = clipStarts[clips.count - 1], to = max(layersSpan?.end ?? 0, from)
            if to - from < Self.gapMin { clips.removeLast() } else { clips[clips.count - 1].setGap(to - from) }
        }
        if let to = overlays.filter({ stretched.contains($0.id) }).map(\.end).max() { lasts(until: to) }

        return shift
    }
}
