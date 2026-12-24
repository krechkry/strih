import Foundation

// What the hand does to the timeline, as plain arithmetic: no player, no window (see CutsTests).
//
// The project keeps the clips of the main track one after another with nothing between them. An empty place is a clip of
// its own, a gap: switched off, with no file behind it. The iPhone plays it as a clip that is switched off.
//
// These run twice (what is on screen, then what is on disk, where Claude may have changed something meanwhile), so they
// name things by their id and a piece they make gets the same id both times.

extension Clip {
    /// How long a gap can be at most (seconds).
    static let gapLength = 36_000.0

    static func gap(_ length: Double) -> Clip {
        var c = Clip(mediaFile: gapFile, sourceDuration: gapLength)
        c.outPoint = min(max(0, length), gapLength)
        c.disabled = true
        c.still = true
        c.volume = 0
        return c
    }

    /// The part of the clip between two times on the timeline counted from its start (`from` and `to` inside it).
    /// Its look, curve and keyframes stay on their frames. nil: shorter than a gap worth keeping.
    func part(from: Double, to: Double) -> Clip? {
        let d = duration
        let a = max(0, from), b = min(d, to)
        guard b - a > Project.gapMin else { return nil }
        if a <= Project.gapMin / 2 && b >= d - Project.gapMin / 2 { return self }
        let rt = retime
        var c = self
        let headCut = a > Project.gapMin / 2, tailCut = b < d - Project.gapMin / 2
        let src0 = headCut ? rt.source(atLocal: a) : inPoint
        let src1 = tailCut ? rt.source(atLocal: b) : outPoint
        guard src1 - src0 > 1e-6 else { return nil }
        c.inPoint = src0
        c.outPoint = src1
        if hasCurve, outPoint > inPoint {
            let len = outPoint - inPoint
            c.speedCurve = subCurve((src0 - inPoint) / len, (src1 - inPoint) / len)
        }
        // what belonged to the end that was cut away goes with it
        if headCut { c.cut = nil; c.anim.inAnim = .none; c.fadeIn = 0 }
        if tailCut { c.anim.outAnim = .none; c.fadeOut = 0 }
        return c
    }
}

extension Project {
    /// Shorter than this, an empty place is closed (half a frame at 60 fps).
    static let gapMin = 1.0 / 120

    /// A clip and where it starts on the timeline.
    struct Placed {
        var clip: Clip
        var start: Double
        var end: Double { start + clip.duration }
    }

    /// The clips with their places, gaps left out.
    var placedClips: [Placed] {
        let starts = clipStarts
        return clips.indices.filter { !clips[$0].isGap }.map { Placed(clip: clips[$0], start: starts[$0]) }
    }

    var hasGaps: Bool { clips.contains(where: \.isGap) }

    /// The clips back on the main track at their places, with gaps where nothing is. Where one starts before the clip
    /// before it ends (a transition's overlap), it simply follows. A transition into a clip that now comes after an
    /// empty place goes. `keep`: the gaps that were there keep their ids where they stay the same (a selected gap).
    mutating func setPlaced(_ placed: [Placed]) {
        let old = clips.filter(\.isGap)
        var used = Set<UUID>()
        var out: [Clip] = []
        var end = 0.0   // where the clips put in so far end
        for p in placed.sorted(by: { $0.start < $1.start }) {
            var c = p.clip
            // the overlap of its transition is already in its start: only what's more than that is empty
            let shrink = out.last.map { Self.cutShape(c.cut, $0, c).shrink } ?? 0
            let empty = p.start - (end - shrink)
            if empty > Self.gapMin {
                c.cut = nil
                let length = p.start - end
                if length > Self.gapMin {
                    var g = Clip.gap(length)
                    g.id = .made(from: "gap", c.id.uuidString, String(length))
                    // (between two clips of a fast Stack it plays fast with them)
                    if let v = out.last?.outerSpeed, abs(v - 1) > 1e-9, v == c.outerSpeed, let s = stack(of: c.id), out.last.map({ s.clipIDs.contains($0.id) }) == true { (g.outerSpeed, g.outPoint) = (v, length * v) }
                    if let same = old.first(where: { !used.contains($0.id) && abs($0.duration - length) < Self.gapMin }) { g.id = same.id }
                    used.insert(g.id)
                    out.append(g)
                    end += g.duration
                }
            }
            if out.isEmpty { c.cut = nil }
            end += c.duration - (out.last.map { Self.cutShape(c.cut, $0, c).shrink } ?? 0)
            out.append(c)
        }
        clips = out
    }

    /// An empty place at the end of the main track while something still shows or plays there (a title over nothing,
    /// a sound that goes on): the video stays as long as it was, at most to the end of the last such thing.
    mutating func holdEnd(_ end: Double) {
        let last = max(overlays.map(\.end).max() ?? 0, audio.map { $0.start + $0.duration }.max() ?? 0)
        reach(min(end, last))
    }

    /// The video lasts at least until `to`: nothing on the first track there, what is on the others shows.
    mutating func reach(_ to: Double) {
        let now = duration
        guard to - now > Self.gapMin else { return }
        if clips.last?.isGap == true {
            clips[clips.count - 1].outPoint += to - now
        } else {
            var g = Clip.gap(to - now)
            g.id = .made(from: "gap at the end", id.uuidString, String(to))
            clips.append(g)
        }
    }

    /// Gaps next to each other become one, a gap nothing plays over at the very end goes.
    mutating func tidyGaps() {
        guard hasGaps else { return }
        let end = duration
        setPlaced(placedClips)
        holdEnd(end)
    }

    // MARK: Lifting

    /// Takes the clips out and leaves their places empty: nothing else moves.
    mutating func lift(_ ids: Set<UUID>) {
        let end = duration
        setPlaced(placedClips.filter { !ids.contains($0.clip.id) })
        holdEnd(end)
    }

    // MARK: Overwriting

    /// Clears `range` on the main track: clips inside it go, those partly in it are cut there. `except`: left alone.
    static func carved(_ placed: [Placed], _ range: ClosedRange<Double>, except: Set<UUID> = []) -> [Placed] {
        let a = range.lowerBound, b = range.upperBound
        guard b - a > gapMin else { return placed }
        var out: [Placed] = []
        for p in placed {
            if except.contains(p.clip.id) || p.end <= a + gapMin / 2 || p.start >= b - gapMin / 2 { out.append(p); continue }
            if p.start < a - gapMin / 2, let head = p.clip.part(from: 0, to: a - p.start) {
                out.append(Placed(clip: head, start: p.start))
            }
            if p.end > b + gapMin / 2, var tail = p.clip.part(from: b - p.start, to: p.clip.duration) {
                // cut in two: the second piece is a clip of its own
                if p.start < a - gapMin / 2 { tail.id = .made(from: p.clip.id.uuidString, "after", String(tail.inPoint)) }
                out.append(Placed(clip: tail, start: b))
            }
        }
        return out
    }

    /// Stretches of the timeline out and the rest closed up.
    mutating func cutOut(_ list: [ClosedRange<Double>]) {
        for r in list.sorted(by: { $0.lowerBound > $1.lowerBound }) {
            setPlaced(Self.carved(placedClips, r))
            if let g = zip(clips, clipStarts).first(where: { $0.isGap && $1 < r.upperBound - 1e-6 && $1 + $0.duration > r.lowerBound + 1e-6 }) { clips.removeAll { $0.id == g.0.id } }
        }
    }
    /// Only this part of the timeline stays.
    mutating func leave(only r: ClosedRange<Double>) {
        let end = duration
        cutOut([(r.upperBound, end), (0, r.lowerBound)].filter { $0.0 < $0.1 - Self.gapMin }.map { $0.0...$0.1 })
        clips.first.map { if $0.cut != nil { clips[0].cut = nil } }
    }

    /// The clips put `by` seconds later (earlier when negative) over whatever is there; the places they came from
    /// stay empty. They never start before 0. Returns how far they really went.
    @discardableResult
    mutating func moveOver(_ ids: Set<UUID>, by: Double) -> Double {
        let all = placedClips
        var moving = all.filter { ids.contains($0.clip.id) }
        guard let first = moving.map(\.start).min() else { return 0 }
        let d = max(by, -first)
        guard abs(d) > 1e-6 else { return 0 }
        let end = duration
        var rest = all.filter { !ids.contains($0.clip.id) }
        for k in moving.indices {
            moving[k].start += d
            // a transition only stays between two clips that moved together
            if let i = all.firstIndex(where: { $0.clip.id == moving[k].clip.id }), i == 0 || !ids.contains(all[i - 1].clip.id) {
                moving[k].clip.cut = nil
            }
        }
        for m in moving { rest = Self.carved(rest, m.start...m.end) }
        // what came right after a moved clip had its transition with it
        for k in rest.indices {
            if let i = all.firstIndex(where: { $0.clip.id == rest[k].clip.id }), i > 0, ids.contains(all[i - 1].clip.id) {
                rest[k].clip.cut = nil
            }
        }
        setPlaced(rest + moving)
        holdEnd(end)
        return d
    }

    /// `new` put on the main track at `t` over what is there (F10, a drop): nothing else moves.
    mutating func overwrite(_ new: [Clip], at t: Double) {
        var at = max(0, t)
        var add: [Placed] = []
        for var c in new { c.cut = nil; add.append(Placed(clip: c, start: at)); at += c.duration }
        guard let first = add.first else { return }
        setPlaced(Self.carved(placedClips, first.start...at) + add)
    }

    /// `new` put in at `t`, everything from there on moves later by their length (F9); a clip under `t` is cut there.
    /// Returns the time added (0: nothing was put in).
    @discardableResult
    mutating func insert(_ new: [Clip], at t: Double) -> Double {
        let length = new.reduce(0) { $0 + $1.duration }
        guard length > Self.gapMin else { return 0 }
        let t = max(0, t)
        var out = opened(at: t, length)
        var at = t
        for var c in new { c.cut = nil; out.append(Placed(clip: c, start: at)); at += c.duration }
        setPlaced(out)
        return length
    }

    /// The clips with `length` seconds of room made at `t`; one that plays there is cut.
    func opened(at t: Double, _ length: Double) -> [Placed] {
        var out: [Placed] = []
        for p in placedClips {
            if p.end <= t + Self.gapMin / 2 { out.append(p); continue }
            if p.start >= t - Self.gapMin / 2 {
                var q = p
                q.start += length
                if abs(p.start - t) < Self.gapMin / 2 { q.clip.cut = nil }
                out.append(q)
                continue
            }
            if let head = p.clip.part(from: 0, to: t - p.start) { out.append(Placed(clip: head, start: p.start)) }
            if var tail = p.clip.part(from: t - p.start, to: p.clip.duration) {
                tail.id = .made(from: p.clip.id.uuidString, "after", String(tail.inPoint))
                out.append(Placed(clip: tail, start: t + length))
            }
        }
        return out
    }

    // MARK: Trimming without moving the rest

    /// One edge of a clip at the timeline time `t`: shorter leaves an empty place, longer goes over it and over the
    /// neighbour. Stays inside the clip's footage. Returns false when nothing changed.
    @discardableResult
    mutating func setEdge(_ id: UUID, leading: Bool, to t: Double) -> Bool {
        let all = placedClips
        guard let k = all.firstIndex(where: { $0.clip.id == id }) else { return false }
        let p = all[k], end = duration
        let range = p.clip.trimLengthRange(leading: leading)
        let want = leading ? p.end - max(0, t) : t - p.start
        let length = min(max(want, range.lowerBound), range.upperBound)
        guard abs(length - p.clip.duration) > 1e-6 else { return false }
        var c = p.clip.trimmed(toLength: length, leading: leading)
        let start = leading ? p.end - c.duration : p.start
        var rest = all.filter { $0.clip.id != id }
        if leading, k > 0 {
            // a transition into it stays only while the two still touch
            if c.cut != nil, start > all[k - 1].end + Self.gapMin { c.cut = nil }
        }
        rest = Self.carved(rest, start...(start + c.duration), except: overlapping(k, all, c))
        if !leading, k + 1 < all.count, let j = rest.firstIndex(where: { $0.clip.id == all[k + 1].clip.id }), rest[j].clip.cut != nil,
           abs(c.duration - p.clip.duration) > Self.gapMin { rest[j].clip.cut = nil }
        setPlaced(rest + [Placed(clip: c, start: start)])
        holdEnd(end)
        return true
    }

    /// The neighbour a clip overlaps through its transition isn't cut by its own transition.
    private func overlapping(_ k: Int, _ all: [Placed], _ c: Clip) -> Set<UUID> {
        guard k > 0, c.cut != nil else { return [] }
        return [all[k - 1].clip.id]
    }
}

extension Project {
    var starts: [(clip: Clip, start: Double)] { Array(zip(clips, clipStarts)).map { ($0.0, $0.1) } }

    func index(_ id: UUID) -> Int? { clips.firstIndex { $0.id == id } }

    /// The clip under a time. At a cut: the one that starts there.
    func clip(at t: Double) -> (clip: Clip, start: Double)? {
        let s = starts
        return s.last { t >= $0.start - Self.gapMin / 2 && t < $0.start + $0.clip.duration - Self.gapMin / 2 } ?? nil
    }

    /// Every cut on the main track, the start and the end with them.
    var cutTimes: [Double] {
        let s = starts
        return s.map(\.start) + [s.last.map { $0.start + $0.clip.duration } ?? 0]
    }

    // MARK: The hand's edits

    /// Cuts everything `ids` name at `t`. When none of it is there: whatever lies under `t` on any track (but
    /// not on locked ones).
    mutating func split(_ ids: Set<UUID>, at t: Double) throws {
        var any = false, ids = ids
        let under = { (a: Double, b: Double) in t > a + 0.05 && t < b - 0.05 }
        let pics = picture.all, hit = pics.filter { under($0.start, $0.end) }.map(\.id)
        // (right at a cut of the picture the sounds aren't cut alone)
        let atCut = hit.isEmpty && pics.contains { t > $0.start - 0.05 && t < $0.end + 0.05 }
        let sounds = audio.filter { under($0.start, $0.end) }.map(\.id), pieces = hit + (atCut ? sounds.filter { ids.contains($0) } : sounds)
        if ids.isDisjoint(with: pieces) { ids = Set(pieces).subtracting(locked) }
        if let (c, start) = clip(at: t), ids.contains(c.id), !c.isGap, let new = c.halvesNew(at: t - start) {
            let (lines, sounds, layers) = (captionTracks, audio, overlays)
            let together = rig
            rig = nil   // (in a podcast a cut moves nothing either)
            defer { rig = together }
            try apply(.split(clip: c.id, at: c.retime.source(atLocal: t - start), new: new))
            (captionTracks, audio, overlays) = (lines, sounds, layers)   // a cut moves nothing
            any = true
        }
        for o in overlays where ids.contains(o.id) && t > o.start + 0.05 && t < o.end - 0.05 {
            guard case .layer(let a)? = Piece.layer(o).part(from: 0, to: t - o.start, canvas.aspect),
                  case .layer(var b)? = Piece.layer(o).part(from: t - o.start, to: o.duration, canvas.aspect) else { continue }
            b.id = .made(from: o.id.uuidString, "after", String(t))
            guard let k = overlays.firstIndex(where: { $0.id == o.id }) else { continue }
            overlays[k] = a
            overlays.insert(b, at: k + 1)
            if let n = stacks.firstIndex(where: { $0.layerIDs.contains(o.id) }) { stacks[n].layerIDs.append(b.id) }
            any = true
        }
        for a in audio where ids.contains(a.id) && t > a.start + 0.05 && t < a.end - 0.05 {
            guard let x = a.part(from: 0, to: t - a.start), var y = a.part(from: t - a.start, to: a.duration) else { continue }
            y.id = .made(from: a.id.uuidString, "after", String(t))
            let k = audio.firstIndex { $0.id == a.id }!
            audio[k] = x
            audio.insert(y, at: k + 1)
            any = true
        }
        guard !any else { return }
        if let (c, start) = clip(at: t), !c.isGap, min(t - start, start + c.duration - t) <= 0.05 { throw EditError(L("There is a cut here already. Move the playhead a little.", "Tady už střih je. Posuň playhead o kousek dál.")) }
        throw EditError(L("Put the playhead where you want the cut.", "Posuň playhead tam, kde chceš střihnout."))
    }

    /// Takes things out. `close`: what comes after moves up, otherwise their places stay empty.
    mutating func remove(_ ids: Set<UUID>, close: Bool) {
        overlays.removeAll { ids.contains($0.id) }
        audio.removeAll { ids.contains($0.id) }
        for k in captionTracks.indices { captionTracks[k].cues.removeAll { ids.contains($0.id) } }
        let mine = Set(clips.filter { ids.contains($0.id) }.map(\.id))
        guard !mine.isEmpty else { return }
        // an empty place itself always closes
        if close || clips.allSatisfy({ !mine.contains($0.id) || $0.isGap }) {
            clips.removeAll { mine.contains($0.id) }
            tidyGaps()
        } else { lift(mine) }
    }

    /// An edge of a clip: with `close` the rest follows, otherwise it stays and an empty place opens (or the edge goes
    /// over the neighbour). `length`: how long the clip is then.
    mutating func trim(_ id: UUID, leading: Bool, toLength length: Double, close: Bool) {
        guard let k = index(id) else { return }
        let r = clips[k].trimLengthRange(leading: leading), l = min(max(length, r.lowerBound), r.upperBound)
        if close || clips[k].isGap {
            clips[k] = clips[k].trimmed(toLength: l, leading: leading)
        } else {
            let s = clipStarts[k]
            setEdge(id, leading: leading, to: leading ? s + clips[k].duration - l : s + l)
        }
    }

    /// The cut between two clips moves by `dt`, the video stays as long as it was.
    mutating func roll(_ left: UUID, _ right: UUID, by dt: Double) {
        guard let i = index(left), i + 1 < clips.count, clips[i + 1].id == right else { return }
        let d = rollRange(i).clamp(dt), a = clips[i], b = clips[i + 1]
        clips[i] = a.trimmed(toLength: a.duration + d, leading: false)
        clips[i + 1] = b.trimmed(toLength: b.duration - d, leading: true)
    }
    func rollRange(_ i: Int) -> ClosedRange<Double> {
        let a = clips[i], b = clips[i + 1], ra = a.trimLengthRange(leading: false), rb = b.trimLengthRange(leading: true)
        let lo = max(ra.lowerBound - a.duration, b.duration - rb.upperBound), hi = min(ra.upperBound - a.duration, b.duration - rb.lowerBound)
        return min(lo, 0)...max(hi, 0)
    }

    /// Music the app put under the whole video (it fades out at its end, or it begins with the video and is cut where the
    /// video ends) ends with it again after the video got shorter or longer. What the hand put somewhere stays as long as
    /// it is. `all`: any music that ended with the video, after
    /// a tool went through all of it (pauses out).
    mutating func musicToEnd(from was: Project, all: Bool = false) {
        let end = duration, before = was.duration
        guard abs(end - before) > 0.02, end > 0.5 else { return }
        let shut = was.locked, talk = isRigged ? Set(rig!.parts.map(\.file)) : []
        func under(_ a: AudioItem) -> Bool { (a.fadeOut ?? 0) > 0 || a.start < 0.02 && a.sourceDuration - a.inPoint - a.duration * a.speed > 0.1 }
        for a in was.audio where a.duration > (all ? 5 : 1) && (all || under(a)) && abs(a.end - before) < 0.06 && !shut.contains(a.id) && !talk.contains(a.file) {
            guard let k = audio.firstIndex(where: { $0.id == a.id }), audio[k].start == a.start, audio[k].duration == a.duration, end - a.start > 1 else { continue }
            audio[k].duration = min(end - a.start, (a.sourceDuration - a.inPoint) / max(a.speed, 0.05))
        }
    }

    /// The video lasts until the last thing that is heard, as it does for what is seen. A song that already went on
    /// after the end of the video (projects from the iPhone) doesn't make it longer until somebody changes its length.
    mutating func hear(since was: Project) {
        guard audio != was.audio || clips != was.clips else { return }
        let long = was.duration, over = was.audio.filter { $0.end > long + 0.05 }
        let heard = audio.filter { a in
            !over.contains { o in o.file == a.file && (abs(o.end - a.end) < 0.01 || o.id == a.id && abs(o.duration - a.duration) < 0.01 && a.start < long) }
        }
        if clips.last?.isGap == true {
            // the empty place at the end is as long as something is seen or heard over it
            let need = max(overlays.map(\.end).max() ?? 0, heard.map(\.end).max() ?? 0, over.isEmpty ? 0 : long)
            if duration > need + Self.gapMin { setPlaced(placedClips); reach(need) }
        }
        reach(heard.map(\.end).max() ?? 0)
    }

    /// The clips dropped between others: they go where the cut nearest to `t` is, the rest makes room.
    mutating func reorder(_ ids: Set<UUID>, to t: Double) {
        let moving = clips.filter { ids.contains($0.id) }
        guard !moving.isEmpty else { return }
        let anchor = slot(t, without: ids)
        var rest = clips.filter { !ids.contains($0.id) }
        // transitions of the clips that lost their neighbour
        for k in rest.indices where rest[k].cut != nil {
            let was = index(rest[k].id)!
            if was == 0 || k == 0 || clips[was - 1].id != rest[k - 1].id { rest[k].cut = nil }
        }
        let at = anchor.flatMap { id in rest.firstIndex { $0.id == id } } ?? rest.count
        var m = moving
        m[0].cut = nil
        if at < rest.count { rest[at].cut = nil }
        rest.insert(contentsOf: m, at: at)
        if !rest.isEmpty { rest[0].cut = nil }
        clips = rest
    }
    /// The clip the dropped ones would come before (nil: the end).
    func slot(_ t: Double, without ids: Set<UUID>) -> UUID? {
        var at = 0.0
        for c in clips where !ids.contains(c.id) {
            if t < at + c.duration / 2 { return c.id }
            at += c.duration
        }
        return nil
    }
}

extension ClosedRange {
    func clamp(_ v: Bound) -> Bound { Swift.min(Swift.max(v, lowerBound), upperBound) }
}

extension Clip {
    /// The id of the second half when cut `t` seconds from its start, nil: too close to an edge.
    func halvesNew(at t: Double) -> UUID? {
        guard t > 0.05, t < duration - 0.05 else { return nil }
        return .made(from: id.uuidString, "split", String(retime.source(atLocal: t)))
    }
}

extension Project {
    /// A held picture put into a clip at a moment of its footage, the clip is cut there.
    mutating func hold(_ still: Clip, in id: UUID, at src: Double) throws {
        guard let k = index(id) else { throw EditError(L("The clip is gone.", "Klip už tu není.")) }
        let c = clips[k], start = clipStarts[k], local = c.retime.local(atSource: src)
        let inside = local > 0.05 && c.duration - local > 0.05
        let held = stack(of: id).flatMap { s in stackTime(s).map { (s.id, start + local - $0.start) } }
        if inside { try split([id], at: start + local) }
        clips.insert(still, at: inside || local > 0.05 ? k + 1 : k)
        if !inside, local <= 0.05 { clips[k].cut = clips[k + 1].cut; clips[k + 1].cut = nil }
        joinStack(still.id, with: id)
        // a Stack's keyframes after the held picture stay with their footage
        // (before its first one: the whole Stack starts sooner, see `keepStackTime`)
        if let held, held.1 > 0.05, let n = stacks.firstIndex(where: { $0.id == held.0 }) { stacks[n].insertTime(at: held.1, still.duration) }
    }
}

extension Project {
    /// A text or a picture behind the person in the clips it lies over (they get a mask that finds the person), or in
    /// front of them again (a mask that did nothing else goes).
    mutating func behind(_ id: UUID, _ on: Bool) {
        guard let k = overlays.firstIndex(where: { $0.id == id }) else { return }
        overlays[k].behindSubject = on
        let back = overlays.filter(\.behindSubject), words = captionTracks.contains { $0.style.behindSubject }
        for p in placedClips where !p.clip.isGap && p.start < overlays[k].end - 0.02 && p.end > overlays[k].start + 0.02 {
            guard let i = index(p.clip.id) else { continue }
            if on { if clips[i].mask == nil { clips[i].mask = SubjectMask() } } else if clips[i].mask == SubjectMask(), !words, !back.contains(where: { $0.start < p.end && $0.end > p.start }) { clips[i].mask = nil }
        }
    }
}

extension Project {
    /// A clip on any track falls apart into these pieces of it, one right after another. The time between them closes
    /// by the same rule as anywhere (see `along`). Pieces of a clip in a Stack stay in it, `stack`: those of any other clip
    /// become one.
    mutating func fall(_ id: UUID, into parts: [Clip], stack: Bool = false) throws {
        guard !parts.isEmpty else { return }
        let was = self
        guard let x = footage.first(where: { $0.clip.id == id }) else { throw EditError(L("The clip is gone.", "Klip už tu není.")) }
        let lane = overlayLanes[id] ?? 1, rt = x.clip.retime
        var steps: [Step] = [], at = 0.0
        for c in parts {
            let a = rt.local(atSource: c.inPoint)
            if a - at > 0.001 { steps.append(Step(t: x.start + a, d: at - a, lane: lane)) }
            at = rt.local(atSource: c.outPoint)
        }
        if x.clip.duration - at > 0.001 { steps.append(Step(t: x.end, d: at - x.clip.duration, lane: lane)) }
        if let k = index(id) {
            clips.replaceSubrange(k...k, with: parts)
            if self.stack(of: id) != nil { for c in parts where c.id != id { joinStack(c.id, with: id) } } else if stack, parts.count > 1 {
                var s = ClipStack(clipIDs: parts.map(\.id))
                s.id = .made(from: id.uuidString, "pieces")
                putStack(s)
            }
            along(steps, since: was, moved: true)
            return tidyGaps()
        }
        guard let k = overlays.firstIndex(where: { $0.id == id }) else { return }
        var t = x.start, new: [Overlay] = []
        for c in parts { new.append(Overlay.of(c, at: t, canvas: canvas.aspect, was: overlays[k])); t += c.duration }
        for n in new.indices { (new[n].track, new[n].lane) = (overlays[k].track, lane) }
        overlays.replaceSubrange(k...k, with: new)
        if let n = stacks.firstIndex(where: { $0.layerIDs.contains(id) }) { stacks[n].layerIDs += new.map(\.id).filter { $0 != id } } else if stack, new.count > 1 {
            var s = ClipStack(clipIDs: [])
            (s.id, s.layerIDs) = (.made(from: id.uuidString, "pieces"), new.map(\.id))
            stacks.append(s)
        }
        along(steps, since: was, keep: Set(parts.map(\.id)))
    }
}
