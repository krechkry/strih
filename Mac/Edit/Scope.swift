import Foundation

/// What a tool works with when nobody says so. One rule for the window and for Claude (Krystof 2026-12-24, as he knows
/// it from DaVinci): what is picked comes first, then the stretch marked with In and Out, otherwise the whole timeline.
///
/// `picked` are only things the tool can work with: a caption line that is picked doesn't make a filter forget the
/// marked stretch. A tool that can't work on a part of a thing (the volume of a clip) takes the things that lie in the
/// stretch whole and says so.
enum Scope: Equatable {
    case all, part(ClosedRange<Double>), picked(Set<UUID>)

    static func rule(picked: Set<UUID>, marked: ClosedRange<Double>?, in p: Project) -> Scope {
        if !picked.isEmpty { return .picked(picked) }
        if let r = p.marked(marked) { return .part(r) }
        return .all
    }

    var part: ClosedRange<Double>? { if case .part(let r) = self { r } else { nil } }
}

extension Project {
    /// The marked stretch as far as the video goes. nil: nothing is marked, or nothing is there any more.
    func marked(_ r: ClosedRange<Double>?) -> ClosedRange<Double>? {
        guard let r else { return nil }
        let a = max(0, r.lowerBound), b = min(duration, r.upperBound)
        return b - a > 0.05 ? a...b : nil
    }

    /// The marks after In or Out was pressed at `t`. A new In behind the old Out (or a new Out before the old In) starts
    /// another stretch: the old mark that is on the wrong side goes, not the new one. nil: nothing could be between them.
    func marking(_ was: ClosedRange<Double>?, start: Bool, at t: Double) -> ClosedRange<Double>? {
        var a = was?.lowerBound ?? 0, b = was?.upperBound ?? duration
        if start { a = t; if b - a <= 0.05 { b = duration } } else { b = t; if b - a <= 0.05 { a = 0 } }
        return b - a > 0.05 ? a...b : nil
    }

    /// Whether something that plays from `a` to `b` lies in the stretch. Two frames at an edge set by hand don't count.
    static func lies(_ a: Double, _ b: Double, in r: ClosedRange<Double>) -> Bool {
        min(b, r.upperBound) - max(a, r.lowerBound) > min(0.1, (b - a) / 2)
    }

    /// Clips of the first track, layers above it and sounds that lie in the stretch, also those that go on past it.
    func things(in r: ClosedRange<Double>) -> Set<UUID> {
        var out = Set<UUID>()
        for (c, start) in zip(clips, clipStarts) where !c.isGap && Self.lies(start, start + c.duration, in: r) { out.insert(c.id) }
        for o in overlays where Self.lies(o.start, o.end, in: r) { out.insert(o.id) }
        for a in audio where Self.lies(a.start, a.start + a.duration, in: r) { out.insert(a.id) }
        return out
    }

    /// Where these things play, those that touch or play at once as one stretch.
    func places(of ids: Set<UUID>) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = []
        for (c, start) in zip(clips, clipStarts) where ids.contains(c.id) && !c.isGap { out.append(start...(start + c.duration)) }
        for o in overlays where ids.contains(o.id) { out.append(o.start...max(o.start, o.end)) }
        for a in audio where ids.contains(a.id) { out.append(a.start...(a.start + a.duration)) }
        return CaptionFit.merged(out)
    }

    /// The parts of the timeline a tool goes through.
    func stretches(_ s: Scope) -> [ClosedRange<Double>] {
        switch s {
        case .all: duration > 0 ? [0...duration] : []
        case .part(let r): [r]
        case .picked(let ids): places(of: ids)
        }
    }

    /// The project for listening to these things only. A clip with no sound of its own lets the sounds under it be heard:
    /// that is its voice taken out onto a track of its own.
    func hearing(only ids: Set<UUID>) -> Project {
        var p = self, silent: [ClosedRange<Double>] = []
        let starts = clipStarts
        for k in p.clips.indices where !p.clips[k].isGap {
            if !ids.contains(p.clips[k].id) { p.clips[k].volume = 0 }
            else if p.clips[k].isOff || p.clips[k].volume <= 0.001 { silent.append(starts[k]...(starts[k] + p.clips[k].duration)) }
        }
        for k in p.overlays.indices where p.overlays[k].kind.isVideo {
            if !ids.contains(p.overlays[k].id) { p.overlays[k].volume = 0 }
            else if p.overlays[k].isOff || p.overlays[k].volume <= 0.001 { silent.append(p.overlays[k].start...p.overlays[k].end) }
        }
        p.audio.removeAll { a in
            if ids.contains(a.id) { return false }
            return a.isOff || !silent.contains { min($0.upperBound, a.start + a.duration) - max($0.lowerBound, a.start) > 0.05 }
        }
        return p
    }

    /// Only what plays in the stretch, everything at the time it was: for listening to a piece of a long project.
    func near(_ r: ClosedRange<Double>) -> Project {
        var p = self
        let from = r.lowerBound - 1, to = r.upperBound + 1
        p.overlays.removeAll { !$0.kind.isVideo || $0.isOff || $0.volume <= 0.001 || $0.end < from || $0.start > to }
        p.audio.removeAll { $0.start + $0.duration < from || $0.start > to }
        let some = zip(clips, clipStarts).filter { $0.1 < to && $0.1 + $0.0.duration > from }
        p.clips = some.map(\.0)
        guard let first = some.first, first.1 > 0 else { return p }
        // (an empty place as long as what was before)
        var g = Clip(mediaFile: Clip.gapFile, sourceDuration: first.1)
        (g.outPoint, g.disabled, g.still, g.volume) = (first.1, true, true, 0)
        p.clips[0].cut = nil
        p.clips.insert(g, at: 0)
        return p
    }

    /// Whether anything can be heard in the stretch. (Robo songs are only for cutting to.)
    func sounds(in r: ClosedRange<Double>) -> Bool {
        let some = things(in: r)
        return clips.contains { some.contains($0.id) && !$0.isOff && !$0.still && $0.volume > 0.001 }
            || overlays.contains { some.contains($0.id) && !$0.isOff && $0.kind.isVideo && $0.volume > 0.001 }
            || audio.contains { some.contains($0.id) && !$0.isOff && !$0.isRobo && $0.volume > 0.001 }
    }

    // MARK: A look of a part

    /// The adjustment layer that lies exactly over the stretch, over the whole picture.
    func layer(over r: ClosedRange<Double>, but shut: Set<UUID> = []) -> Overlay? {
        overlays.last { o in
            guard o.isAdjustment, !o.isOff, o.area == nil, !shut.contains(o.id) else { return false }
            return abs(o.start - r.lowerBound) < 0.02 && abs(o.end - r.upperBound) < 0.02
        }
    }
    /// A look for a stretch goes on an adjustment layer exactly over it, so no clip has to be cut for it. Returns the one
    /// that is there, or a new one with the id `new`.
    @discardableResult
    mutating func coat(_ r: ClosedRange<Double>, new: UUID, but shut: Set<UUID> = []) -> UUID {
        if let o = layer(over: r, but: shut) { return o.id }
        var o = Overlay(kind: .adjustment, start: r.lowerBound, duration: r.long)
        o.id = new
        placeUnderSigns(&o)
        overlays.append(o)
        return new
    }
    /// Over the footage, but under texts and stickers: a look on the clips themselves wouldn't change those either.
    private mutating func placeUnderSigns(_ o: inout Overlay) {
        normalizeOverlays()
        let (a, b) = (o.start + 0.001, o.end - 0.001)
        let busy = overlays.filter { $0.start < b && $0.end > a }
        func isSign(_ x: Overlay) -> Bool { !x.isAdjustment && x.clip == nil && (!x.kind.isVideo || x.loop != nil) }
        let low = busy.filter(isSign).compactMap(\.track).max(), pics = busy.filter { !isSign($0) }.compactMap(\.track).min() ?? .max
        // (tracks with switches keep their numbers: there it goes on top, as any new layer)
        guard let low, low < pics, tracks == nil else { return placeNewOverlay(&o) }
        if pics == low + 1 {
            for k in overlays.indices { if let t = overlays[k].track, t > low { overlays[k].track = t + 1 } }
        }
        o.track = low + 1
    }

    /// Where the footage of a stretch lies after an edit, from its first piece to its last.
    func hull(_ r: ClosedRange<Double>, in new: Project) -> ClosedRange<Double>? {
        let now = moved([r], to: new)
        guard let a = now.first?.lowerBound, let b = now.last?.upperBound, b - a > 0.05 else { return nil }
        return a...b
    }
    /// A look over a stretch belongs to the footage under it: when time went out of it (or in, when a clip plays slower)
    /// the layer is as long as what is there now. `settled`: nothing moves the layers after this any more.
    mutating func keepLooks(since was: Project, settled: Bool = true, but shut: Set<UUID> = []) {
        let end = (was.clipStarts.last ?? 0) + (was.clips.last?.duration ?? 0)
        for k in overlays.indices where overlays[k].isAdjustment && !shut.contains(overlays[k].id) {
            guard let o = was.overlays.first(where: { $0.id == overlays[k].id }), o.end <= end + 0.02, let r = was.hull(o.start...o.end, in: self) else { continue }
            // (what still has to move it asks where its start was)
            let from = settled ? r.lowerBound : was.firstKept(o.start, o.end, in: self) ?? o.start
            // never over the next one on its track
            let me = overlays[k], next = settled ? overlays.filter { $0.id != me.id && $0.track == me.track && $0.start > from + 0.05 }.map(\.start).min() : nil
            overlays[k].start = from
            // (the end is asked for a hair before the edge)
            let long = abs(r.long - o.duration) < 0.002 ? o.duration : r.long
            overlays[k].duration = min(long, (next ?? .infinity) - from)
        }
    }
    /// Other layers with a look that lie in the stretch: looks add up there.
    func looks(in r: ClosedRange<Double>, but id: UUID) -> [Overlay] {
        overlays.filter { $0.isAdjustment && !$0.isOff && $0.id != id && Self.lies($0.start, $0.end, in: r) && ($0.filter != nil || !$0.fxs.isEmpty || $0.effects != Effects()) }
    }

    /// The stretch by the footage at its ends.
    func named(_ r: ClosedRange<Double>) -> EditCommand.Stretch? {
        let all = zip(clips, clipStarts).filter { $0.0.duration > 0 }
        guard let a = all.last(where: { $0.1 <= r.lowerBound + 0.001 }) ?? all.first, let b = all.first(where: { $0.1 + $0.0.duration >= r.upperBound - 0.001 }) ?? all.last else { return nil }
        func at(_ x: (Clip, Double), _ t: Double) -> Double { x.0.retime.source(atLocal: min(max(0, t - x.1), x.0.duration)) }
        return .init(first: a.0.id, from: at(a, r.lowerBound), last: b.0.id, to: at(b, r.upperBound))
    }
    /// Where that is now.
    func stretch(_ s: EditCommand.Stretch) throws -> ClosedRange<Double> {
        func at(_ id: UUID, _ t: Double) throws -> Double {
            guard let k = clips.firstIndex(where: { $0.id == id }) else { throw EditError("the clip at the edge of this part is not on the timeline any more") }
            return clipStarts[k] + min(max(0, clips[k].retime.local(atSource: t)), clips[k].duration)
        }
        let a = try at(s.first, s.from), b = try at(s.last, s.to)
        guard b - a > 0.05 else { throw EditError("nothing is left of this part") }
        return a...b
    }

    // MARK: A mix of a part

    /// What of the files is heard in the stretch.
    func mixParts(in r: ClosedRange<Double>) -> [AutoMixPart] {
        let some = things(in: r)
        return AutoMixPart.merged(plays.filter { some.contains($0.id) }.map { p in
            let a = p.source(max(0, r.lowerBound - p.start)), b = p.source(min(p.end, r.upperBound) - p.start)
            return AutoMixPart(file: p.file, start: min(a, b), end: max(a, b))
        })
    }
    /// The mix for everything it was for but this stretch. nil: nothing of it is left.
    func mix(without r: ClosedRange<Double>) -> AutoMixState? {
        guard var m = autoMix else { return nil }
        let rest = (m.part ?? mixParts(in: 0...duration)).flatMap { $0.without(mixParts(in: r)) }
        guard !rest.isEmpty else { return nil }
        if m.part == nil { m.whole = true }
        m.part = rest
        return m
    }
    /// Where these pieces are heard in one clip or sound now.
    func heard(_ id: UUID, _ parts: [AutoMixPart]) -> [ClosedRange<Double>] {
        guard let p = plays.first(where: { $0.id == id }) else { return [] }
        return CaptionFit.merged(parts.filter { $0.file == p.file }.compactMap { x in
            let a = max(x.start, p.span.lowerBound), b = min(x.end, p.span.upperBound)
            guard b - a > 0.05 else { return nil }
            let from = p.start + p.local(a), to = p.start + p.local(b)
            return min(from, to)...max(from, to)
        })
    }
    /// The sounds a mix is about.
    func mixed(by m: AutoMixState) -> [AutoMixAnalyzer.Input] {
        let all = AutoMixAnalyzer.inputs(self)
        guard let parts = m.part else { return all }
        return all.filter { !heard($0.id, parts).isEmpty }
    }

    // MARK: Edited meanwhile

    /// Something that plays: which moment of its file is where on the timeline.
    private struct Plays {
        var id: UUID, file: String, start: Double, end: Double
        var source: (Double) -> Double, local: (Double) -> Double, span: ClosedRange<Double>
    }
    private var plays: [Plays] {
        func made(_ c: Clip, _ start: Double) -> Plays {
            let r = c.retime
            return Plays(id: c.id, file: c.mediaFile, start: start, end: start + c.duration, source: { r.source(atLocal: $0) }, local: { r.local(atSource: $0) }, span: c.inPoint...max(c.inPoint, c.outPoint))
        }
        let A = canvas.aspect
        return zip(clips, clipStarts).filter { !$0.0.isGap }.map { made($0.0, $0.1) }
            + overlays.compactMap { o in o.kind.isVideo ? o.asClip(canvas: A).map { made($0, o.start) } : nil }
            + audio.map { a in Plays(id: a.id, file: a.file, start: a.start, end: a.start + a.duration, source: { a.inPoint + $0 * a.speed }, local: { ($0 - a.inPoint) / a.speed }, span: a.inPoint...(a.inPoint + max(0, a.duration * a.speed))) }
    }

    /// Words heard in these things, and the places they were heard in, where they are after an edit of the project: with
    /// their footage, whatever track it is on now. What was cut out is gone.
    func follow(_ words: [CaptionWord], of ids: Set<UUID>, to new: Project) -> (words: [CaptionWord], places: [ClosedRange<Double>]) {
        let mine = plays.filter { ids.contains($0.id) }, there = new.plays
        func now(_ t: Double, _ p: Plays) -> (t: Double, of: UUID)? {
            let src = p.source(min(max(0, t - p.start), p.end - p.start))
            func has(_ x: Plays) -> Bool { x.file == p.file && src >= x.span.lowerBound - 0.02 && src <= x.span.upperBound + 0.02 }
            guard let x = there.first(where: { $0.id == p.id && has($0) }) ?? there.first(where: has) else { return nil }
            return (min(max(x.start, x.start + x.local(src)), x.end), x.id)
        }
        var out: [CaptionWord] = [], places: [ClosedRange<Double>] = []
        for w in words {
            let mid = (w.start + w.end) / 2
            guard let p = mine.first(where: { mid >= $0.start - 0.05 && mid <= $0.end + 0.05 }), let m = now(mid, p) else { continue }
            var n = w
            let a = now(w.start, p), b = now(w.end, p)
            n.start = a?.of == m.of ? a!.t : m.t
            n.end = max(n.start + 0.04, b?.of == m.of ? b!.t : m.t)
            out.append(n)
        }
        for p in mine {
            places += Self.spans(from: p.start, to: p.end) { now($0, p)?.t }
        }
        return (out.sorted { $0.start < $1.start }, CaptionFit.merged(places))
    }

    /// The same for parts of the timeline: they go with the footage of the first track.
    func moved(_ parts: [ClosedRange<Double>], to new: Project) -> [ClosedRange<Double>] {
        let was = places, now = new.places
        return CaptionFit.merged(parts.flatMap { r in
            clips.indices.flatMap { k -> [ClosedRange<Double>] in
                let a = max(r.lowerBound, was.starts[k]), b = min(r.upperBound, was.starts[k] + was.lengths[k])
                return b - a > 0.001 ? Self.spans(from: a, to: b) { moved($0, to: new, was, now)?.time } : []
            }
        })
    }

    /// The stretches a function of time makes of one: it is asked every tenth of a second, a jump or nothing ends one.
    private static func spans(from a: Double, to b: Double, _ at: (Double) -> Double?) -> [ClosedRange<Double>] {
        let n = max(1, min(2000, Int(((b - a) / 0.1).rounded(.up)))), step = (b - a) / Double(n)
        var out: [ClosedRange<Double>] = [], run: (Double, Double)?
        for k in 0...n {
            let m = at(min(a + Double(k) * step, b - 0.0005))
            if let m, let r = run, m >= r.1 - 0.001, m - r.1 < max(0.5, step * 12) { run = (r.0, max(r.1, m)); continue }
            if let r = run, r.1 > r.0 { out.append(r.0...r.1) }
            run = m.map { ($0, $0) }
        }
        if let r = run, r.1 > r.0 { out.append(r.0...r.1) }
        return out
    }
}

extension AutoMixPart {
    /// What stays of it. Bits shorter than a tenth of a second don't.
    func without(_ some: [AutoMixPart]) -> [AutoMixPart] {
        var out: [AutoMixPart] = [], at = start
        for x in Self.merged(some.filter { $0.file == file && $0.end > start && $0.start < end }) {
            if x.start - at > 0.1 { out.append(AutoMixPart(file: file, start: at, end: x.start)) }
            at = max(at, x.end)
        }
        if end - at > 0.1 { out.append(AutoMixPart(file: file, start: at, end: end)) }
        return out
    }
    static func merged(_ all: [AutoMixPart]) -> [AutoMixPart] {
        Dictionary(grouping: all, by: \.file).sorted { $0.key < $1.key }.flatMap { f, some in
            CaptionFit.merged(some.map { $0.start...max($0.start, $0.end) }).map { AutoMixPart(file: f, start: $0.lowerBound, end: $0.upperBound) }
        }
    }
}

extension ClosedRange where Bound == Double {
    var long: Double { upperBound - lowerBound }

    /// Where the stretch lies after these parts of the timeline went out and the rest closed up. nil: nothing is left.
    func without(_ holes: [ClosedRange<Double>]) -> ClosedRange<Double>? {
        func moved(_ t: Double) -> Double { t - holes.reduce(0) { $0 + Swift.max(0, Swift.min(t, $1.upperBound) - $1.lowerBound) } }
        let a = moved(lowerBound), b = moved(upperBound)
        return b - a > 0.05 ? a...b : nil
    }

    /// The part of it inside the others.
    func within(_ some: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        some.compactMap { r in
            let a = Swift.max(lowerBound, r.lowerBound), b = Swift.min(upperBound, r.upperBound)
            return b - a > 1e-6 ? a...b : nil
        }
    }
}

// MARK: - Captions of a part

extension Captions {
    /// The marked stretch in whole lines: a line over its edge is made again when most of it is inside, otherwise it stays
    /// as it is. So no sentence is broken where In or Out was put. Inside a single line it means that line.
    func whole(_ r: ClosedRange<Double>) -> ClosedRange<Double> {
        func line(at t: Double) -> CaptionCue? { cues.first { $0.start < t - 0.01 && $0.end > t + 0.01 } }
        let first = line(at: r.lowerBound), last = line(at: r.upperBound)
        if let first, first.id == last?.id { return first.start...first.end }
        var (a, b) = (r.lowerBound, r.upperBound)
        if let q = first { a = q.end - a > (q.end - q.start) / 2 ? q.start : q.end }
        if let q = last { b = b - q.start > (q.end - q.start) / 2 ? q.end : q.start }
        return b - a > 0.05 ? a...b : r
    }

    /// New captions for some stretches of the timeline. Lines outside stay as they are, with every correction. A line
    /// over an edge keeps the words that are outside. A word on an edge belongs to the side its middle lies on, and when
    /// it was there before, to the side it was on, so none is there twice and none is lost.
    /// Returns the new lines.
    @discardableResult
    mutating func renew(_ heard: [CaptionWord], in some: [ClosedRange<Double>], cuts new: [Double] = [], seed: UUID) -> [UUID] {
        let rs = CaptionFit.merged(some)
        guard !rs.isEmpty else { return [] }
        absorbEdits()
        func inside(_ w: CaptionWord) -> Bool { let m = (w.start + w.end) / 2; return rs.contains { m >= $0.lowerBound && m < $0.upperBound } }

        // what stays
        var kept: [CaptionCue] = []
        for q in cues {
            if q.words.isEmpty {
                let m = (q.start + q.end) / 2
                if !rs.contains(where: { m >= $0.lowerBound && m < $0.upperBound }) { kept.append(q) }
                continue
            }
            let stay = q.words.indices.filter { !inside(q.words[$0]) }
            if stay.count == q.words.count { kept.append(q); continue }
            // (the stretch can lie in the middle of a line, then a piece stays on both sides)
            var runs: [[Int]] = []
            for k in stay { if let last = runs.last?.last, last == k - 1 { runs[runs.count - 1].append(k) } else { runs.append([k]) } }
            for (n, run) in runs.enumerated() { kept.append(q.piece(run, first: n == 0, style)) }
        }

        // what comes
        let old = words
        words = old.filter { !inside($0) }
        func belongs(_ w: CaptionWord) -> Bool {
            // (words follow each other: those that can touch it are near)
            var best: (w: CaptionWord, both: Double)?
            for o in old where o.end > w.start && o.start < w.end {
                let both = min(o.end, w.end) - max(o.start, w.start)
                if both > best?.both ?? 0 { best = (o, both) }
            }
            guard let best, best.both > 0.5 * min(best.w.end - best.w.start, w.end - w.start) else { return inside(w) }
            return inside(best.w)
        }
        let fresh = heard.filter(belongs).sorted { $0.start < $1.start }
        let edges = rs.flatMap { [$0.lowerBound, $0.upperBound] }
        var lines = CaptionCutter.cues(from: fresh, style: style, cuts: new + edges)
        for k in lines.indices { lines[k].id = .made(from: seed.uuidString, "line", String(k)) }

        // side by side: what stayed has its place, only a long tail over a new line gives way
        kept.sort { $0.start < $1.start }
        for k in lines.indices {
            if let b = kept.lastIndex(where: { $0.start <= lines[k].start }), kept[b].end > lines[k].start {
                let over = kept[b].end - lines[k].start, said = kept[b].words.last?.end ?? kept[b].start
                if over < 0.3, lines[k].end - kept[b].end > 0.2 { lines[k].start = kept[b].end } else { kept[b].end = max(kept[b].start + 0.1, min(kept[b].end, max(said, lines[k].start - 0.02))) }
            }
            if let a = kept.firstIndex(where: { $0.start > lines[k].start }), kept[a].start < lines[k].end {
                let said = lines[k].words.last?.end ?? lines[k].start
                // (its words come later than the line itself: it waits for the new one)
                if kept[a].start < said, let own = kept[a].words.first?.start, own > kept[a].start { kept[a].start = min(own, said) }
                lines[k].end = max(lines[k].start + 0.1, min(lines[k].end, kept[a].start - 0.02))
            }
        }
        words = (words + fresh).sorted { $0.start < $1.start }
        cues = (kept + lines).sorted { $0.start < $1.start }
        let left = (cuts ?? []).filter { t in !rs.contains { t > $0.lowerBound && t < $0.upperBound } }
        let all = Set(left + new).sorted()
        cuts = all.isEmpty ? nil : all
        return lines.map(\.id)
    }
}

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

extension CaptionCue {
    /// Some words of the line in a row (`run`), the rest went.
    fileprivate func piece(_ run: [Int], first: Bool, _ style: CaptionStyle) -> CaptionCue {
        var n = self
        n.words = run.map { words[$0] }
        let t = text(keeping: run)
        n.text = t != text ? t : CaptionCutter.wrap(n.words.map(\.text).joined(separator: " "), maxChars: style.maxChars, lines: max(1, style.lines))
        if run[0] > 0 { n.start = n.words[0].start }
        if !first { n.id = .made(from: id.uuidString, "rest", String(run[0])) }
        if run[run.count - 1] < words.count - 1 { n.end = max(n.start + 0.1, n.words[n.words.count - 1].end) }
        return n
    }
}
