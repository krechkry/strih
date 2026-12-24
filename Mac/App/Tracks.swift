import Foundation
@testable import Bombocut

// The timeline's tracks as the person sees them (Krystof 2026-12-24: "všechny clips jsou main clips"): V1, V2, V3 from
// the bottom up, everything on them moves, trims and cuts the same way. Plain arithmetic like Cuts.swift, see TracksTests.
//
// The file keeps the first track as `clips` and what lies higher as layers (`overlays`), so the iPhone opens it as
// before. A clip that goes up becomes a layer with the whole clip in it (LayerClip) and comes down as the clip it was.
// A title, a sticker or a picture put on V1 stays a layer over an empty place there (`Overlay.lane` 1).

/// One thing on a picture track.
enum Piece: Equatable {
    case clip(Clip, at: Double)
    case layer(Overlay)

    var id: UUID { switch self { case .clip(let c, _): c.id; case .layer(let o): o.id } }
    var length: Double { switch self { case .clip(let c, _): c.duration; case .layer(let o): o.duration } }
    var end: Double { start + length }
    var start: Double {
        get { switch self { case .clip(_, let t): t; case .layer(let o): o.start } }
        set { switch self { case .clip(let c, _): self = .clip(c, at: newValue); case .layer(var o): o.start = newValue; self = .layer(o) } }
    }
    func at(_ t: Double) -> Piece { var p = self; p.start = t; return p }
    func named(_ id: UUID) -> Piece { switch self { case .clip(var c, let t): c.id = id; return .clip(c, at: t); case .layer(var o): o.id = id; return .layer(o) } }

    /// Out of its Stack: a copy is a clip of its own.
    var alone: Piece {
        guard case .clip(var c, let t) = self else { return self }
        if abs(c.outerSpeed - 1) > 1e-9 {
            if c.hasCurve { c.speedCurve = c.speedCurve?.map { SpeedPoint(t: $0.t, v: $0.v * c.outerSpeed) } } else { c.speed = c.rate }
            c.outerSpeed = 1
        }
        c.stackBlur = 0
        return .clip(c, at: t)
    }

    /// The clip it is, wherever it lies. nil: a title, a picture, a sticker, or a video only the layers can show.
    func clip(_ canvas: Double) -> Clip? { switch self { case .clip(let c, _): c; case .layer(let o): o.asClip(canvas: canvas) } }
    /// The transition into it.
    var cut: CutTransition? {
        get { switch self { case .clip(let c, _): c.cut; case .layer(let o): o.clip?.clip.cut } }
        set { switch self { case .clip(var c, let t): c.cut = newValue; self = .clip(c, at: t); case .layer(var o): o.clip?.clip.cut = newValue; self = .layer(o) } }
    }

    /// The part of it between two times counted from its start, on the same frames. nil: too short.
    func part(from a: Double, to b: Double, _ canvas: Double) -> Piece? {
        switch self {
        case .clip(let c, let t): return c.part(from: a, to: b).map { .clip($0, at: t + max(0, a)) }
        case .layer(let o):
            let a = max(0, a), b = min(o.duration, b)
            if a < 1e-6, b > o.duration - 1e-6 { return self }
            if o.clip != nil, let c = o.asClip(canvas: canvas) { return c.part(from: a, to: b).map { .layer(.of($0, at: o.start + a, canvas: canvas, was: o)) } }
            return o.trimmed(head: a, tail: o.duration - b).map { .layer($0) }
        }
    }

    /// How long it can be, pulled by one edge.
    func lengths(leading: Bool, _ canvas: Double) -> ClosedRange<Double> {
        if let c = clip(canvas) { return c.trimLengthRange(leading: leading) }
        guard case .layer(let o) = self, case .video(_, let long, let from) = o.kind else { return 0.1...36_000 }
        return o.isCurved ? 0.1...max(0.1, o.duration) : 0.1...max(0.1, leading ? o.duration + from / o.speed : (long - from) / o.speed)
    }

    /// `length` long, the other edge stays where it is.
    func sized(_ length: Double, leading: Bool, _ canvas: Double) -> Piece {
        let l = lengths(leading: leading, canvas).clamp(length), end = end
        switch self {
        case .clip(let c, let t):
            let n = c.trimmed(toLength: l, leading: leading)
            return .clip(n, at: leading ? end - n.duration : t)
        case .layer(let o):
            if o.clip != nil || o.isCurved, let c = o.asClip(canvas: canvas) {
                let n = c.trimmed(toLength: l, leading: leading)
                return .layer(.of(n, at: leading ? end - n.duration : o.start, canvas: canvas, was: o))
            }
            return .layer(o.withLength(l, leading: leading))
        }
    }

    /// As it is written on a higher track.
    func layer(_ canvas: Double) -> Overlay { switch self { case .clip(let c, let t): .of(c, at: t, canvas: canvas); case .layer(let o): o } }
    /// As a clip of the first track; nil when it has something only a layer can (a blend with what is under it, a pin).
    func first(_ canvas: Double) -> Clip? {
        switch self {
        case .clip(let c, _): return c
        case .layer(let o):
            guard o.blend == .normal, !o.behindSubject, o.pin == nil, o.extra.isEmpty, o.clip?.extra.isEmpty ?? true else { return nil }
            return o.asClip(canvas: canvas)
        }
    }
}

extension Overlay {
    /// Shorter or longer from one side.
    func withLength(_ l: Double, leading: Bool) -> Overlay {
        let d = duration - l
        if d > 0 { return trimmed(head: leading ? d : 0, tail: leading ? 0 : d) ?? self }
        var o = self
        if leading {
            if case .video(let f, let long, let from) = kind { o.kind = .video(file: f, sourceDuration: long, inPoint: max(0, from + d * speed)) }
            o.start += d
            for k in o.keys.indices { o.keys[k].t -= d }
        }
        o.duration = l
        return o
    }
}

extension AudioItem {
    /// The part of it between two times counted from its start.
    func part(from a: Double, to b: Double) -> AudioItem? {
        let a = max(0, a), b = min(duration, b)
        guard b - a > 0.02 else { return nil }
        var n = self
        if a > 1e-6 { n.start += a; n.inPoint += a * speed; n.fadeIn = nil }
        if b < duration - 1e-6 { n.fadeOut = nil }
        n.duration = b - a
        return n
    }
}

/// What lies on the picture tracks, 1 is V1. Empty places are just empty.
struct Board: Equatable {
    var lanes: [Int: [Piece]] = [:]
    var top: Int { lanes.filter { !$0.value.isEmpty }.keys.max() ?? 1 }
    var all: [Piece] { lanes.values.flatMap { $0 } }
    func find(_ id: UUID) -> (lane: Int, piece: Piece)? {
        for (l, some) in lanes { if let p = some.first(where: { $0.id == id }) { return (l, p) } }
        return nil
    }

    /// Who comes right before each, touching it (a transition needs that).
    fileprivate func before(_ canvas: Double) -> [UUID: (id: UUID, file: String)] {
        var out: [UUID: (id: UUID, file: String)] = [:]
        for some in lanes.values {
            let some = some.sorted { $0.start < $1.start }
            for (a, b) in zip(some, some.dropFirst()) where b.cut != nil && b.start <= a.end + Project.gapMin {
                if let c = a.clip(canvas) { out[b.id] = (a.id, c.mediaFile) }
            }
        }
        return out
    }

    /// `range` cleared: what is in it goes, what sticks out is cut there.
    static func carved(_ some: [Piece], _ range: ClosedRange<Double>, _ canvas: Double) -> [Piece] {
        let a = range.lowerBound, b = range.upperBound, e = Project.gapMin / 2
        guard b - a > Project.gapMin else { return some }
        var out: [Piece] = []
        for p in some {
            if p.end <= a + e || p.start >= b - e { out.append(p); continue }
            if p.start < a - e, let head = p.part(from: 0, to: a - p.start, canvas) { out.append(head) }
            if p.end > b + e, var tail = p.part(from: b - p.start, to: p.length, canvas) {
                if p.start < a - e { tail = tail.named(.made(from: p.id.uuidString, "after", String(b - p.start))) }
                out.append(tail)
            }
        }
        return out
    }

    /// What comes after an empty place moves up by its length.
    static func closed(_ some: [Piece], _ holes: [ClosedRange<Double>]) -> [Piece] {
        some.map { p in p.at(p.start - holes.filter { $0.upperBound <= p.start + Project.gapMin }.reduce(0) { $0 + $1.upperBound - $1.lowerBound }) }
    }

    /// Room made at `t`; what plays there is cut.
    static func opened(_ some: [Piece], at t: Double, _ length: Double, _ canvas: Double) -> [Piece] {
        let e = Project.gapMin / 2
        return some.flatMap { p -> [Piece] in
            if p.end <= t + e { return [p] }
            if p.start >= t - e { return [p.at(p.start + length)] }
            return [p.part(from: 0, to: t - p.start, canvas), p.part(from: t - p.start, to: p.length, canvas).map { $0.at(t + length).named(.made(from: p.id.uuidString, "after", String(t - p.start))) }].compactMap { $0 }
        }
    }
}

extension Project {
    static let mostLanes = 64

    /// Which picture track every layer lies on.
    var overlayLanes: [UUID: Int] {
        guard !overlays.isEmpty else { return [:] }
        var out: [UUID: Int] = [:], last = 1
        let rows = Dictionary(grouping: overlays) { $0.track ?? -1 }.sorted { $0.key > $1.key }.map(\.value)
        for (k, row) in rows.enumerated() {
            let own = row.compactMap(\.lane).min()
            // titles and stickers lying on V1 itself, where it is empty
            let first = k == 0 && own == 1 && { let some = placedClips; return row.allSatisfy { o in !some.contains { $0.start < o.end - 0.02 && $0.end > o.start + 0.02 } } }()
            let n = first ? 1 : max(last + 1, min(own ?? 0, Self.mostLanes))
            for o in row { out[o.id] = n }
            last = n
        }
        return out
    }

    var picture: Board {
        let lane = overlayLanes
        var p = Board()
        p.lanes[1] = placedClips.map { .clip($0.clip, at: $0.start) }
        for o in overlays { p.lanes[lane[o.id] ?? 2, default: []].append(.layer(o)) }
        for l in p.lanes.keys { p.lanes[l]!.sort { $0.start < $1.start } }
        return p
    }

    /// An empty place on a higher track that can be picked and closed (those on V1 are clips of their own).
    struct Hole { var id: UUID; var lane: Int; var range: ClosedRange<Double> }
    var holes: [Hole] {
        guard !overlays.isEmpty else { return [] }
        return picture.lanes.filter { $0.key > 1 }.sorted { $0.key < $1.key }.flatMap { l, some -> [Hole] in
            var end = 0.0, out: [Hole] = []
            for p in some {
                if p.start - end > Self.gapMin { out.append(Hole(id: .made(from: "hole", p.id.uuidString), lane: l, range: end...p.start)) }
                end = max(end, p.end)
            }
            return out
        }
    }

    // MARK: Writing it back

    /// The picture tracks as they are now. `was`: how they were before the hand touched them (which clips were next to
    /// each other). The video lasts as long as anything the hand put somewhere.
    mutating func lay(_ new: Board, was: Board? = nil, end: Double? = nil) {
        let was = was ?? picture, A = canvas.aspect, end = end ?? duration
        let old = Dictionary(was.all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), beside = was.before(A)
        var base: [Placed] = [], layers: [Overlay] = [], row = 0
        for lane in new.lanes.keys.sorted(by: >) {
            var some = new.lanes[lane]!.sorted { $0.start < $1.start }
            guard !some.isEmpty else { continue }
            for k in some.indices where some[k].cut != nil {
                // a transition stays between two that were next to each other and still are
                let a = k > 0 ? some[k - 1] : nil, had = beside[some[k].id]
                if let a, let had, a.end >= some[k].start - Self.gapMin, a.id == had.id || a.clip(A)?.mediaFile == had.file { continue }
                some[k].cut = nil
            }
            var here: [Overlay] = []
            if lane == 1 {
                for p in some {
                    if let c = p.first(A) { base.append(Placed(clip: c, start: p.start)) } else { here.append(p.layer(A)) }
                }
            } else {
                // clips that lay over each other for a transition have spare footage for it now
                for k in some.indices.dropFirst() where some[k].cut != nil && some[k].start < some[k - 1].end - Self.gapMin {
                    let mid = (some[k].start + some[k - 1].end) / 2
                    if let a = some[k - 1].part(from: 0, to: mid - some[k - 1].start, A) { some[k - 1] = a }
                    let cut = some[k].cut
                    if var b = some[k].part(from: mid - some[k].start, to: some[k].length, A) { b.cut = cut; some[k] = b }
                }
                here = some.map { $0.layer(A) }
            }
            guard !here.isEmpty else { continue }
            for var o in here { o.track = row; o.lane = lane; layers.append(o) }
            row += 1
        }
        overlays = layers
        setPlaced(base)
        holdEnd(end)
        reach(new.all.map { p in
            guard let o = old[p.id], o.start == p.start, abs(o.length - p.length) < 1e-6 else { return p.end }
            return p.end <= end + 0.001 ? p.end : p.start < end ? end : 0
        }.max() ?? 0)
        normalizeOverlays()
    }

    /// A change of V1 that moves what comes after it: what lies over the footage goes with it. (Sounds stay, captions
    /// find their words at the end of the whole edit, see `captions(_:since:)`.)
    mutating func rippling(_ body: (inout Project) throws -> Void) rethrows {
        let was = self, lines = captionTracks, sounds = audio
        try body(&self)
        let lane = was.overlayLanes, before = overlays, held = Set(before.filter { lockedLane(lane[$0.id] ?? 2) }.map(\.id))
        follow(from: was)
        (captionTracks, audio) = (lines, sounds)
        // nothing gets lost: what lay over footage that is gone stays where it was
        let have = Set(overlays.map(\.id))
        for o in before where !have.contains(o.id) { overlays.append(o) }
        for k in overlays.indices where held.contains(overlays[k].id) { if let o = before.first(where: { $0.id == overlays[k].id }) { overlays[k].start = o.start } }
        reach(overlays.filter { o in o.start < was.duration }.map { min($0.end, max(duration, was.duration)) }.max() ?? 0)
        normalizeOverlays()
    }

    // MARK: Taking out

    /// Things out of any track. `close`: what comes after on the same track moves up (on V1 with everything that lies
    /// over the footage), otherwise their places stay empty. An empty place itself always closes.
    mutating func takeOut(_ ids: Set<UUID>, close: Bool) {
        let empty = holes.filter { ids.contains($0.id) }
        audio.removeAll { ids.contains($0.id) }
        for k in captionTracks.indices { captionTracks[k].cues.removeAll { ids.contains($0.id) } }
        let pic = picture, mine = clips.filter { ids.contains($0.id) }
        let low = (pic.lanes[1] ?? []).filter { if case .layer = $0 { ids.contains($0.id) } else { false } }
        let first = mine.contains { !$0.isGap } || !low.isEmpty
        if !empty.isEmpty || pic.lanes.contains(where: { $0.key > 1 && $0.value.contains { ids.contains($0.id) } }) || !low.isEmpty {
            var new = pic
            for l in pic.lanes.keys {
                let gone = pic.lanes[l]!.filter { p in ids.contains(p.id) && !(l == 1 && low.allSatisfy { $0.id != p.id }) }.map { $0.start...$0.end }
                var rest = pic.lanes[l]!.filter { p in l == 1 ? low.allSatisfy { $0.id != p.id } : !ids.contains(p.id) }
                if l > 1 { rest = Board.closed(rest, empty.filter { $0.lane == l }.map(\.range) + (close && !first ? gone : [])) }
                new.lanes[l] = rest
            }
            lay(new)
        }
        guard first || !mine.isEmpty else { return }
        if close || !first {
            rippling { q in
                q.remove(Set(mine.map(\.id)), close: true)
                if !low.isEmpty { q.cutOut(low.map { $0.start...$0.end }) }
            }
        } else if !mine.isEmpty { lift(Set(mine.map(\.id))) }
    }

    /// A stretch of the timeline out of every picture track that isn't locked.
    mutating func takeOut(_ r: ClosedRange<Double>, close: Bool) {
        let was = picture, A = canvas.aspect, length = r.upperBound - r.lowerBound, close = close && !lockedLane(1)
        var pic = was
        for l in was.lanes.keys where !lockedLane(l) {
            pic.lanes[l] = was.lanes[l]!.flatMap { p -> [Piece] in
                // a title over all of it stays one title
                if close, case .layer(let o) = p, !o.kind.isVideo, p.start < r.lowerBound - Self.gapMin, p.end > r.upperBound + Self.gapMin { return [p.sized(p.length - length, leading: false, A)] }
                let some = Board.carved([p], r, A)
                return close ? some.map { $0.start >= r.upperBound - Self.gapMin ? $0.at($0.start - length) : $0 } : some
            }
        }
        lay(pic, was: was, end: close ? max(0, duration - length) : nil)
    }

    // MARK: Edges

    /// One edge of a thing on a picture track. `close`: the rest of the track follows, otherwise the edge leaves an
    /// empty place or goes over the neighbour.
    mutating func pull(_ id: UUID, leading: Bool, toLength length: Double, close: Bool) {
        if let k = index(id) {
            if close || clips[k].isGap { return rippling { $0.trim(id, leading: leading, toLength: length, close: true) } }
            trim(id, leading: leading, toLength: length, close: false)
            // a title lying on V1 gives way like a clip would
            let pic = picture, some = pic.lanes[1] ?? []
            guard let me = some.first(where: { $0.id == id }), some.contains(where: { if case .layer = $0 { $0.start < me.end - Self.gapMin && $0.end > me.start + Self.gapMin } else { false } }) else { return }
            var new = pic
            new.lanes[1] = some.flatMap { p -> [Piece] in if case .layer = p { Board.carved([p], me.start...me.end, canvas.aspect) } else { [p] } }
            return lay(new)
        }
        var pic = picture
        guard let (lane, p) = pic.find(id) else { return }
        var n = p.sized(length, leading: leading, canvas.aspect), rest = pic.lanes[lane]!.filter { $0.id != id }
        let d = n.length - p.length
        guard abs(d) > 1e-6 else { return }
        if close, lane > 1 {
            if leading { n.start = p.start }
            rest = rest.map { $0.start >= p.end - Self.gapMin ? $0.at($0.start + d) : $0 }
        } else {
            rest = Board.carved(rest, n.start...n.end, canvas.aspect)
        }
        pic.lanes[lane] = rest + [n]
        lay(pic)
    }

    /// How far the cut between two things that touch can go.
    func cutRange(_ a: UUID, _ b: UUID) -> ClosedRange<Double> {
        if let i = index(a), i + 1 < clips.count, clips[i + 1].id == b { return rollRange(i) }
        let pic = picture, A = canvas.aspect
        guard let x = pic.find(a)?.piece, let y = pic.find(b)?.piece else { return 0...0 }
        let ra = x.lengths(leading: false, A), rb = y.lengths(leading: true, A)
        let lo = max(ra.lowerBound - x.length, y.length - rb.upperBound), hi = min(ra.upperBound - x.length, y.length - rb.lowerBound)
        return min(lo, 0)...max(hi, 0)
    }
    /// The cut between two moves, nothing else does.
    mutating func moveCut(_ a: UUID, _ b: UUID, by dt: Double) {
        if index(a) != nil, index(b) != nil { return roll(a, b, by: dt) }
        var pic = picture
        let d = cutRange(a, b).clamp(dt), A = canvas.aspect
        guard abs(d) > 1e-6, let (lane, x) = pic.find(a), let (l, y) = pic.find(b), l == lane else { return }
        pic.lanes[lane] = pic.lanes[lane]!.map { $0.id == a ? x.sized(x.length + d, leading: false, A) : $0.id == b ? y.sized(y.length - d, leading: true, A) : $0 }
        lay(pic)
    }

    // MARK: Moving

    /// Things carried by the hand: `by` seconds and `up` tracks, over whatever is there. `copy`: the originals stay (a
    /// stamp made outside, so the same edit makes the same ids). `close`: the places they came from close.
    mutating func carry(_ ids: Set<UUID>, by dt: Double, up: Int = 0, copy: UUID? = nil, close: Bool = false) {
        let was = picture
        let mine = was.lanes.flatMap { l, some in some.filter { ids.contains($0.id) }.map { (lane: l, piece: $0) } }
        guard let first = mine.map(\.piece.start).min(), let low = mine.map(\.lane).min() else { return }
        let d = max(dt, -first), u = max(up, 1 - low)
        guard abs(d) > 1e-6 || u != 0 || copy != nil else { return }
        if close, copy == nil { takeOut(ids, close: true) }
        var pic = copy == nil ? (close ? picture : was) : was
        if copy == nil { for l in pic.lanes.keys { pic.lanes[l]!.removeAll { ids.contains($0.id) } } }
        put(mine.map { ($0.lane + u, ($0.piece.at($0.piece.start + d))) }, copy, into: &pic)
        lay(pic, was: was)
    }

    private func put(_ some: [(Int, Piece)], _ copy: UUID?, into pic: inout Board) {
        for (l, p) in some { pic.lanes[l] = Board.carved(pic.lanes[l] ?? [], p.start...p.end, canvas.aspect) }
        for (l, p) in some { pic.lanes[l, default: []].append(copy.map { p.alone.named(.made(from: p.id.uuidString, "copy", $0.uuidString)) } ?? p) }
    }

    /// Room for `length` seconds on these tracks from `t` on. On V1 what lies over the footage goes with it.
    private mutating func room(at t: Double, _ length: Double, on lanes: Set<Int>) -> Board {
        if lanes.contains(1) { rippling { $0.setPlaced($0.opened(at: t, length)) }; return picture }
        var pic = picture
        for l in lanes { pic.lanes[l] = Board.opened(pic.lanes[l] ?? [], at: t, length, canvas.aspect) }
        return pic
    }

    /// With gaps closed: things go between the others on their new track, after `prev` or before `next` (nil both: to
    /// its end).
    mutating func tuck(_ ids: Set<UUID>, after prev: UUID? = nil, before next: UUID?, on lane: Int, up: Int, copy: UUID? = nil) {
        let was = picture
        let mine = was.lanes.flatMap { l, some in some.filter { ids.contains($0.id) }.map { (lane: l, piece: $0) } }
        guard let from = mine.map(\.piece.start).min(), let to = mine.map(\.piece.end).max(), let low = mine.map(\.lane).min(),
              copy != nil || ![prev, next].contains(where: { $0.map(ids.contains) ?? false }) else { return }
        let u = max(up, 1 - low)
        if copy == nil, u == 0, mine.allSatisfy({ if case .clip = $0.piece { true } else { false } }) {
            let rest = clips.filter { !ids.contains($0.id) }
            let to = prev.flatMap { p in rest.firstIndex { $0.id == p } }.map { $0 + 1 < rest.count ? rest[$0 + 1].id : nil } ?? next
            return rippling { $0.reorder(ids, before: to) }
        }
        if copy == nil { takeOut(ids, close: true) }
        let some = picture.lanes[lane] ?? []
        let t = prev.flatMap { n in some.first { $0.id == n }?.end } ?? next.flatMap { n in some.first { $0.id == n }?.start } ?? some.map(\.end).max() ?? 0
        var pic = room(at: t, to - from, on: Set(mine.map { $0.lane + u }))
        put(mine.map { ($0.lane + u, $0.piece.at(t + $0.piece.start - from)) }, copy, into: &pic)
        lay(pic, was: was)
    }

    /// Copied things put down at `t`, every one on the track it came from. `insert`: the rest makes room.
    mutating func paste(_ some: [(lane: Int, piece: Piece)], at t: Double, insert: Bool, copy: UUID) {
        guard let from = some.map(\.piece.start).min(), let to = some.map(\.piece.end).max() else { return }
        var pic = insert ? room(at: t, to - from, on: Set(some.map(\.lane))) : picture
        put(some.map { ($0.lane, $0.piece.at(t + $0.piece.start - from)) }, copy, into: &pic)
        lay(pic)
    }

    /// Everything selected, of any kind: pictures `up` tracks, sounds `down`, captions only along.
    mutating func carry(all ids: Set<UUID>, by dt: Double, up: Int = 0, down: Int = 0, copy: UUID? = nil, close: Bool = false) {
        let pics = picture.all.filter { ids.contains($0.id) }, sounds = audio.filter { ids.contains($0.id) }, cues = captionTracks.flatMap(\.cues).filter { ids.contains($0.id) }
        // together they go no further back than the first of them can
        guard let first = (pics.map(\.start) + sounds.map(\.start) + cues.map(\.start)).min() else { return }
        let d = max(dt, -first)
        if !pics.isEmpty { carry(Set(pics.map(\.id)), by: d, up: up, copy: copy, close: close) }
        if !sounds.isEmpty { carrySounds(Set(sounds.map(\.id)), by: d, down: down, copy: copy) }
        guard !cues.isEmpty, abs(d) > 1e-6 else { return }
        for k in captionTracks.indices {
            let mine = captionTracks[k].cues.filter { ids.contains($0.id) }
            guard !mine.isEmpty else { continue }
            if let copy {
                captionTracks[k].cues += mine.map { q in var n = q; n.id = .made(from: q.id.uuidString, "copy", copy.uuidString); n.shift(d); return n }
            } else { for n in captionTracks[k].cues.indices where ids.contains(captionTracks[k].cues[n].id) { captionTracks[k].cues[n].shift(d) } }
            captionTracks[k].cues.sort { $0.start < $1.start }
        }
    }

    /// The clips put before another one (nil: to the end), the rest makes room.
    mutating func reorder(_ ids: Set<UUID>, before: UUID?) {
        let moving = clips.filter { ids.contains($0.id) }
        guard !moving.isEmpty, before.map({ !ids.contains($0) }) ?? true else { return }
        var rest = clips.filter { !ids.contains($0.id) }
        let at = before.flatMap { id in rest.firstIndex { $0.id == id } } ?? rest.count
        rest.insert(contentsOf: moving, at: at)
        // a transition stays only between two clips that were next to each other
        for k in rest.indices where rest[k].cut != nil {
            let was = index(rest[k].id)!
            if was == 0 || k == 0 || clips[was - 1].id != rest[k - 1].id { rest[k].cut = nil }
        }
        clips = rest
    }

    /// New footage on a track. `insert`: what comes after makes room, otherwise it goes over what is there.
    mutating func bring(_ new: [Clip], at t: Double, lane: Int, insert: Bool) {
        let t = max(0, t), length = new.reduce(0) { $0 + $1.duration }
        guard length > Self.gapMin else { return }
        var pic = insert ? room(at: t, length, on: [lane]) : picture
        var at = t, some: [(Int, Piece)] = []
        for var c in new { c.cut = nil; some.append((lane, .clip(c, at: at))); at += c.duration }
        put(some, nil, into: &pic)
        lay(pic)
    }

    /// The lowest track above V1 where nothing on it or higher is in the way.
    func freeLane(_ r: ClosedRange<Double>) -> Int {
        let pic = picture
        let top = pic.lanes.filter { l, some in some.contains { $0.start < r.upperBound - Self.gapMin && $0.end > r.lowerBound + Self.gapMin } }.keys.max() ?? 1
        return max(2, top + 1)
    }

    // MARK: Clips on any track

    /// Every clip of the picture tracks, also those only a layer can show are left out.
    var footage: [Placed] {
        let A = canvas.aspect
        return placedClips + overlays.compactMap { o in o.kind.isVideo ? o.asClip(canvas: A).map { Placed(clip: $0, start: o.start) } : nil }
    }
    func clipAnywhere(_ id: UUID) -> Clip? {
        clips.first { $0.id == id && !$0.isGap } ?? overlays.first { $0.id == id && $0.kind.isVideo }?.asClip(canvas: canvas.aspect)
    }
    /// The same change to clips on any track. A clip that got longer or shorter moves what comes after it on its track.
    mutating func editClips(_ ids: Set<UUID>, _ body: (inout Clip) throws -> Void) rethrows {
        let A = canvas.aspect, lane = overlayLanes
        var shorter = false
        for k in clips.indices where ids.contains(clips[k].id) && !clips[k].isGap { try body(&clips[k]) }
        for id in overlays.map(\.id) where ids.contains(id) {
            guard let k = overlays.firstIndex(where: { $0.id == id }), var c = overlays[k].asClip(canvas: A) else { continue }
            let was = c, o = overlays[k]
            try body(&c)
            guard c != was else { continue }
            overlays[k] = Overlay.of(c, at: o.start, canvas: A, was: o)
            let d = overlays[k].duration - o.duration
            if abs(d) > 1e-6 { for j in overlays.indices where j != k && lane[overlays[j].id] == lane[id] && overlays[j].start >= o.end - Self.gapMin { overlays[j].start += d } }
            shorter = shorter || d < -1e-6
        }
        if shorter { tidyGaps() }   // no black at the end where it used to reach
    }

    /// The clip that is seen at a time: the highest one there. `off`: also one that is switched off.
    func clip(seenAt t: Double, off: Bool = false) -> Placed? {
        let lane = overlayLanes, here = footage.filter { t >= $0.start - Self.gapMin / 2 && t < $0.end - Self.gapMin / 2 }, seen = off ? here : here.filter { !$0.clip.isOff }
        return (seen.isEmpty ? here : seen).max { (lane[$0.clip.id] ?? 1) < (lane[$1.clip.id] ?? 1) }
    }

    /// Two clips next to each other on a track, where a transition can be. `id`: the second one.
    struct Joint { var id: UUID; var lane: Int; var time: Double; var cut: CutTransition?; var before: Clip; var after: Clip }
    var joints: [Joint] {
        let A = canvas.aspect
        return picture.lanes.sorted { $0.key < $1.key }.flatMap { l, some in
            zip(some, some.dropFirst()).compactMap { a, b in
                guard b.start <= a.end + Self.gapMin, let x = a.clip(A), let y = b.clip(A) else { return nil }
                return Joint(id: b.id, lane: l, time: (max(b.start, min(a.end, b.end)) + b.start) / 2, cut: b.cut, before: x, after: y)
            }
        }
    }

    /// Slower or faster on any track, what comes after on the same track follows.
    mutating func setSpeed(_ ids: [UUID], _ v: Double) throws {
        for id in ids {
            if index(id) != nil { try apply(.speed(clip: id, to: v)) } else { editClips([id]) { $0.speed = min(max(v, 0.1), 100); $0.speedCurve = nil } }
        }
    }
    mutating func setCut(_ id: UUID, _ c: CutTransition?) throws {
        if index(id) != nil { try apply(.transition(clip: id, c)) } else { editClips([id]) { $0.cut = c } }
    }

    // MARK: Sounds

    /// New sounds. `lane` nil: the first track that is free there.
    mutating func bringSounds(_ new: [AudioItem], lane: Int? = nil) {
        guard let lane else { audio += new; return }
        let now = soundLanes
        for k in audio.indices { audio[k].lane = now[audio[k].id] }
        putSounds(new.map { var a = $0; a.lane = lane; return a })
    }

    /// Which sound track every sound lies on, from A1 down: its own when it is free there, the others the first free.
    var soundLanes: [UUID: Int] {
        var ends: [Int: [ClosedRange<Double>]] = [:], out: [UUID: Int] = [:]
        func free(_ l: Int, _ a: AudioItem) -> Bool { !(ends[l] ?? []).contains { $0.lowerBound < a.end - 0.001 && $0.upperBound > a.start + 0.001 } }
        let some = audio.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
        for own in [true, false] {
            for a in some where out[a.id] == nil && (a.lane != nil) == own {
                var l = min(max(a.lane ?? 1, 1), Self.mostLanes)
                while !free(l, a) { l += 1 }
                out[a.id] = l
                ends[l, default: []].append(a.start...max(a.start, a.end))
            }
        }
        return out
    }

    /// Sounds carried by the hand, over whatever is on the track they come to.
    mutating func carrySounds(_ ids: Set<UUID>, by dt: Double, down: Int = 0, copy: UUID? = nil) {
        let lane = soundLanes, mine = audio.filter { ids.contains($0.id) }
        guard let first = mine.map(\.start).min(), let low = mine.compactMap({ lane[$0.id] }).min() else { return }
        let d = max(dt, -first), u = max(down, 1 - low)
        guard abs(d) > 1e-6 || u != 0 || copy != nil else { return }
        for k in audio.indices { audio[k].lane = lane[audio[k].id] }
        if copy == nil { audio.removeAll { ids.contains($0.id) } }
        putSounds(mine.map { a in
            var n = a
            n.start += d
            n.lane = lane[a.id]! + u
            if let copy { n.id = .made(from: a.id.uuidString, "copy", copy.uuidString) }
            return n
        })
    }
    mutating func putSounds(_ new: [AudioItem]) {
        for n in new {
            audio = audio.flatMap { a -> [AudioItem] in
                guard a.lane == n.lane, a.start < n.end - 0.001, a.end > n.start + 0.001 else { return [a] }
                var tail = a.part(from: n.end - a.start, to: a.duration)
                if a.start < n.start - 0.001 { tail?.id = .made(from: a.id.uuidString, "after", String(n.end - a.start)) }
                return [n.start > a.start ? a.part(from: 0, to: n.start - a.start) : nil, n.end < a.end ? tail : nil].compactMap { $0 }
            }
        }
        audio += new
    }
    mutating func pullSound(_ id: UUID, leading: Bool, toLength l: Double) {
        let lane = soundLanes
        for k in audio.indices { audio[k].lane = lane[audio[k].id] }
        guard let k = audio.firstIndex(where: { $0.id == id }) else { return }
        var a = audio.remove(at: k)
        if leading { a.inPoint = max(0, a.inPoint + (a.duration - l) * a.speed); a.start = a.end - l }
        a.duration = l
        putSounds([a])
    }

    // MARK: The heads of the tracks

    static func name(_ lane: Int, sound: Bool = false) -> String { (sound ? "A" : "V") + String(lane) }
    func lockedLane(_ lane: Int, sound: Bool = false) -> Bool { tracks?.locked.contains(Self.name(lane, sound: sound)) ?? false }
    /// Things on locked tracks.
    var locked: Set<UUID> {
        guard let t = tracks, !t.locked.isEmpty else { return [] }
        let pics = picture.lanes.filter { t.locked.contains(Self.name($0.key)) }.values.flatMap { $0.map(\.id) }
        let sounds = soundLanes.filter { t.locked.contains(Self.name($0.value, sound: true)) }.keys
        return Set(pics).union(sounds).union(t.locked.contains("V1") ? clips.filter(\.isGap).map(\.id) : [])
    }

    enum Switch { case hidden, silent, alone, locked }
    func isOn(_ s: Switch, _ track: String) -> Bool {
        guard let t = tracks else { return false }
        let on = switch s { case .hidden: t.hidden; case .silent: t.silent; case .alone: t.alone; case .locked: t.locked }
        return on.contains(track)
    }
    mutating func flip(_ s: Switch, _ track: String) {
        var t = tracks ?? TrackSwitches()
        func turned(_ l: [String]) -> [String] { l.contains(track) ? l.filter { $0 != track } : (l + [track]).sorted() }
        switch s {
        case .hidden: t.hidden = turned(t.hidden)
        case .silent: t.silent = turned(t.silent)
        case .alone: t.alone = turned(t.alone)
        case .locked: t.locked = turned(t.locked)
        }
        tracks = t
        applySwitches()
    }

    /// What the heads of the tracks say, written into the things on them (after every edit: things come and go).
    mutating func applySwitches() {
        guard var t = tracks else { return }
        // as they were
        let off = Set(t.off)
        for k in clips.indices {
            if off.contains(clips[k].id) { clips[k].disabled = nil }
            if clips[k].volume == 0, let v = t.volumes[clips[k].id.uuidString] { clips[k].volume = v }
        }
        for k in overlays.indices {
            if off.contains(overlays[k].id) { overlays[k].disabled = nil }
            if overlays[k].volume == 0, let v = t.volumes[overlays[k].id.uuidString] { overlays[k].volume = v }
        }
        for k in audio.indices where off.contains(audio[k].id) { audio[k].disabled = nil }
        (t.off, t.volumes) = ([], [:])
        // tracks that are gone say nothing any more
        let lane = overlayLanes, sounds = soundLanes
        let there = Set(["V1"] + lane.values.map { Self.name($0) } + sounds.values.map { Self.name($0, sound: true) })
        t.hidden.removeAll { !there.contains($0) }
        t.silent.removeAll { !there.contains($0) }
        t.alone.removeAll { !there.contains($0) }
        t.locked.removeAll { !there.contains($0) }
        func quiet(_ n: String) -> Bool { t.silent.contains(n) || !t.alone.isEmpty && !t.alone.contains(n) }
        for k in clips.indices where !clips[k].isGap {
            if t.hidden.contains("V1"), !clips[k].isOff { clips[k].disabled = true; t.off.append(clips[k].id) }
            if quiet("V1"), clips[k].volume > 0 { t.volumes[clips[k].id.uuidString] = clips[k].volume; clips[k].volume = 0 }
        }
        for k in overlays.indices {
            let n = Self.name(lane[overlays[k].id] ?? 2)
            if t.hidden.contains(n), !overlays[k].isOff { overlays[k].disabled = true; t.off.append(overlays[k].id) }
            if quiet(n), overlays[k].kind.isVideo, overlays[k].volume > 0 { t.volumes[overlays[k].id.uuidString] = overlays[k].volume; overlays[k].volume = 0 }
        }
        for k in audio.indices where quiet(Self.name(sounds[audio[k].id] ?? 1, sound: true)) && !audio[k].isOff { audio[k].disabled = true; t.off.append(audio[k].id) }
        tracks = t.isPlain ? nil : t
    }

    // MARK: Captions of clips that lie higher

    /// What is heard, as one row of clips: V1, and where nobody speaks on it the clips above.
    var voiced: Project {
        let A = canvas.aspect
        let up = overlays.filter { $0.clip != nil && !$0.isOff && $0.volume > 0.001 }.compactMap { o in o.asClip(canvas: A).map { Placed(clip: $0, start: o.start) } }
        guard !up.isEmpty else { return self }
        var q = self, some = placedClips
        let loud = some.filter { !$0.clip.isOff && $0.clip.volume > 0.001 && !$0.clip.still }
        for u in up {
            var free = [u]
            for l in loud { free = Self.carved(free, l.start...l.end) }
            for f in free { some = Self.carved(some, f.start...f.end) + [f] }
        }
        for k in some.indices { some[k].clip.cut = nil }
        q.setPlaced(some)
        return q
    }

    /// The captions after an edit: with their footage also when it went to another track. `was`: before the edit.
    func captions(_ lines: [Captions], since was: Project) -> [Captions] {
        let a = was.voiced, b = voiced
        guard a.timingKey != b.timingKey else { return lines }
        return lines.enumerated().map { k, c in
            // those the hand moved in the same edit are where they belong
            let old = was.captionTracks.indices.contains(k) ? Dictionary(was.captionTracks[k].cues.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) : [:]
            func own(_ q: CaptionCue) -> Bool { old[q.id].map { $0.start != q.start || $0.end != q.end } ?? true }
            var mine = c
            mine.cues.removeAll(where: own)
            var n = mine.remapped(from: a, to: b)
            let have = Set(n.cues.map(\.id))
            // someone else is heard where their clip lies now
            let gone = mine.cues.filter { !have.contains($0.id) }
            if !gone.isEmpty {
                let there = Dictionary(footage.map { ($0.clip.id, $0) }, uniquingKeysWith: { a, _ in a })
                for var q in gone {
                    let mid = (q.start + q.end) / 2
                    guard let at = a.locate(mid), let p = there[at.id], at.src >= p.clip.inPoint - 0.02, at.src <= p.clip.outPoint + 0.02 else { continue }
                    let d = p.start + p.clip.retime.local(atSource: at.src) - mid
                    guard !n.cues.contains(where: { $0.start < q.end + d && $0.end > q.start + d }) else { continue }
                    q.shift(d)
                    n.cues.append(q)
                }
            }
            n.cues += c.cues.filter(own)
            n.cues.sort { $0.start < $1.start }
            return n
        }
    }
}

extension CaptionCue {
    /// The whole line and its words `d` seconds later.
    mutating func shift(_ d: Double) {
        let d = max(d, -start)
        start += d; end += d
        for k in words.indices { words[k].start += d; words[k].end += d }
    }
}
