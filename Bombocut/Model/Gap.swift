import Foundation

/// Free editing on the main track (Mac, docs/mac.md "Audit 1.5.2"): the project keeps its clips one after another
/// with nothing between them, so an empty place on V1 is a clip of its own, a gap: switched off, silent, with no file
/// behind it. Everything that plays or exports treats it like any other clip that is switched off, on the iPhone too;
/// only the Mac makes gaps.
///
/// All of this is timeline arithmetic without a player or a view (see GapTests).
extension Clip {
    /// The name a gap has instead of a media file.
    static let gapFile = "gap"
    /// How long a gap can be at most (seconds).
    static let gapLength = 36_000.0

    static func gap(_ length: Double) -> Clip {
        var c = Clip(mediaFile: gapFile, sourceDuration: gapLength)
        c.outPoint = min(max(0, length), gapLength)
        c.gap = true
        c.disabled = true
        c.soundDetached = true
        c.still = true
        c.volume = 0
        return c
    }

    var isGap: Bool { gap == true }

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
        let to = min(end, last), now = duration
        guard to - now > Self.gapMin else { return }
        if clips.last?.isGap == true {
            clips[clips.count - 1].outPoint += to - now
        } else {
            clips.append(.gap(to - now))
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
                if p.start < a - gapMin / 2 { tail.id = UUID() }
                out.append(Placed(clip: tail, start: b))
            }
        }
        return out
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
                tail.id = UUID()
                out.append(Placed(clip: tail, start: t + length))
            }
        }
        var at = t
        for var c in new { c.cut = nil; out.append(Placed(clip: c, start: at)); at += c.duration }
        setPlaced(out)
        return length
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
