import Foundation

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
    /// As a clip of the first track; nil when it has something only a layer can (it is pinned to a point of the picture, a person covers it).
    func first(_ canvas: Double) -> Clip? {
        switch self {
        case .clip(let c, _): return c
        case .layer(let o):
            guard !o.behindSubject, o.pin == nil, o.extra.isEmpty, o.clip?.extra.isEmpty ?? true else { return nil }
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
    /// What is left of it with `range` cleared.
    func carved(_ range: ClosedRange<Double>) -> [AudioItem] {
        guard start < range.upperBound - 0.001, end > range.lowerBound + 0.001 else { return [self] }
        let head = start < range.lowerBound - 0.001 ? part(from: 0, to: range.lowerBound - start) : nil
        var tail = end > range.upperBound ? part(from: range.upperBound - start, to: duration) : nil
        if head != nil { tail?.id = .made(from: id.uuidString, "after", String(range.upperBound - start)) }
        return [head, tail].compactMap { $0 }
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
            let head = p.start < a - e ? p.part(from: 0, to: a - p.start, canvas) : nil
            if let head { out.append(head) }
            if p.end > b + e, var tail = p.part(from: b - p.start, to: p.length, canvas) {
                if head != nil { tail = tail.named(.made(from: p.id.uuidString, "after", String(b - p.start))) }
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
            let head = p.part(from: 0, to: t - p.start, canvas)
            return [head, p.part(from: t - p.start, to: p.length, canvas).map { x in let x = x.at(t + length); return head == nil ? x : x.named(.made(from: p.id.uuidString, "after", String(t - p.start))) }].compactMap { $0 }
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

    /// A title or a picture lies on V1 among the clips: the empty clip under it is no empty place.
    var mixed: Bool { overlays.contains { $0.lane == 1 } && overlayLanes.values.contains(1) }
    /// An empty place on a higher track that can be picked and closed (those on V1 are clips of their own, unless it is
    /// `mixed`).
    struct Hole { var id: UUID; var lane: Int; var range: ClosedRange<Double>; var sound = false }
    var holes: [Hole] { picHoles + soundHoles }
    private var soundHoles: [Hole] {
        let ear = soundLanes
        return Dictionary(grouping: audio) { ear[$0.id] ?? 1 }.sorted { $0.key < $1.key }.flatMap { l, some -> [Hole] in
            var end = 0.0, out: [Hole] = []
            for a in some.sorted(by: { $0.start < $1.start }) {
                if a.start - end > Self.gapMin { out.append(Hole(id: .made(from: "hole", a.id.uuidString), lane: l, range: end...a.start, sound: true)) }
                end = max(end, a.end)
            }
            return out
        }
    }
    private var picHoles: [Hole] {
        guard !overlays.isEmpty else { return [] }
        let first = mixed ? 1 : 2
        return picture.lanes.filter { $0.key >= first }.sorted { $0.key < $1.key }.flatMap { l, some -> [Hole] in
            var end = 0.0, out: [Hole] = []
            for p in some {
                if p.start - end > Self.gapMin { out.append(Hole(id: .made(from: "hole", p.id.uuidString), lane: l, range: end...p.start)) }
                end = max(end, p.end)
            }
            return out
        }
    }

    /// Empty places on any track.
    var gaps: Set<UUID> { Set(mixed ? [] : clips.filter(\.isGap).map(\.id)).union(holes.map(\.id)) }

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
                // (less than a frame over each other is only rounding, two rows for it would be wrong)
                for k in some.indices.dropFirst() where some[k].cut == nil && some[k].start < some[k - 1].end && some[k].start > some[k - 1].end - Self.gapMin {
                    if let a = some[k - 1].part(from: 0, to: some[k].start - some[k - 1].start, A) { some[k - 1] = a }
                    if some[k].start < some[k - 1].end - 0.0005 { some[k].start = some[k - 1].end }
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

    // MARK: Everything after a place

    /// The time closed or opened at a place: what starts at `t` or later goes `d` seconds on (back when negative).
    /// `lane`: the track the hand works on, `sound`: it is a track for sounds. `alone`: the other tracks stay.
    struct Step {
        var t: Double, d: Double, lane = 1, sound = false, alone = false
    }

    /// What an edit did besides what was asked for, the window says it in a sentence: things that gave way to another
    /// track, and tracks where something stayed. Not a part of the project.
    struct Aside: Equatable { var gone = Set<UUID>(), stayed = Set<Int>(), parted = false, fell = false }
    nonisolated(unsafe) static var aside = Aside()

    /// Which of the things on one track go along with a step (`go`), and which lie in the way of what comes (`off`).
    /// `whole`: what plays across the place stays where it is with everything joined to it, so a row of songs isn't torn
    /// apart, and so does what has no room behind it (`stuck`: there was some).
    private static func along(_ some: [(id: UUID, start: Double, end: Double)], _ s: Step, _ keep: Set<UUID>, whole: Bool) -> (go: Set<UUID>, off: Set<UUID>, stuck: Bool) {
        let e = gapMin, some = some.filter { !keep.contains($0.id) }.sorted { $0.start < $1.start }
        let late = some.filter { $0.start >= s.t - e / 2 }, early = some.filter { $0.start < s.t - e / 2 }
        let across = whole ? early.filter { $0.end > s.t + e } : []
        var held = across.map(\.end).max() ?? -.infinity, go = Set<UUID>(), first = Double.infinity
        for p in late {
            if p.start <= held + e || s.d < 0 && p.start + s.d < held - e { held = max(held, p.end); continue }
            go.insert(p.id)
            first = min(first, p.start)
        }
        let off = s.d < 0 ? early.filter { o in o.end > first + s.d + e && !across.contains { $0.id == o.id } } : []
        return (go, Set(off.map(\.id)), go.count < late.count)
    }

    /// One rule for every track the hand can work on, so what belongs together stays together. The track itself always
    /// goes. What lies above goes along, and what would be in the way there moves to a free track, so nothing is lost.
    /// Sounds go along the same way, only music that plays across the place stays whole. The tracks under a higher one,
    /// and the sounds with them, go all or not at all: only when nothing there is in the way or would be torn apart.
    /// Locked tracks never move.
    /// `moved`: the clips of V1 are already where they belong. `keep`: things that stay whatever their time is.
    mutating func along(_ steps: [Step], since was: Project, moved: Bool = false, keep: Set<UUID> = []) {
        guard steps.contains(where: { abs($0.d) > 1e-6 }) else { return }
        let lane = was.overlayLanes, e = Self.gapMin, before = duration
        var pic = Board(), up: [(from: Int, piece: Piece)] = [], end = before
        pic.lanes[1] = placedClips.map { .clip($0.clip, at: $0.start) }
        for o in overlays { pic.lanes[lane[o.id] ?? o.lane ?? 2, default: []].append(.layer(o)) }
        let now = pic
        var sounds = audio, ear = soundLanes, out: [UUID] = []
        func after(_ start: Double, _ s: Step) -> Bool { start >= s.t - e / 2 }
        func spans(_ l: Int) -> [(id: UUID, start: Double, end: Double)] { pic.lanes[l]!.map { ($0.id, $0.start, $0.end) } }
        func heard(_ l: Int) -> [(id: UUID, start: Double, end: Double)] { sounds.filter { ear[$0.id] == l }.map { ($0.id, $0.start, $0.end) } }
        for s in steps.sorted(by: { $0.t > $1.t }) where abs(s.d) > 1e-6 {
            let own = s.sound ? Int.max : s.lane
            func shift(_ l: Int, _ go: Set<UUID>? = nil) {
                pic.lanes[l] = pic.lanes[l]?.map { p in
                    if moved, l == 1, case .clip = p { return p }
                    return go?.contains(p.id) ?? (!keep.contains(p.id) && after(p.start, s)) ? p.at(p.start + s.d) : p
                }
            }
            func shiftSounds(_ go: Set<UUID>) { for k in sounds.indices where go.contains(sounds[k].id) { sounds[k].start += s.d } }
            if !s.sound { shift(s.lane) }
            if !s.sound, s.lane == 1, !moved { end += s.d }
            if s.sound { shiftSounds(Set(sounds.filter { ear[$0.id] == s.lane && after($0.start, s) }.map(\.id))) }
            if s.alone { continue }
            for l in pic.lanes.keys.sorted() where l > own && !lockedLane(l) {
                let x = Self.along(spans(l), s, keep, whole: false)
                up += pic.lanes[l]!.filter { x.off.contains($0.id) }.map { (l, $0) }
                pic.lanes[l]!.removeAll { x.off.contains($0.id) }
                shift(l, x.go)
            }
            let low = pic.lanes.keys.filter { $0 < own && !lockedLane($0) }, ears = Set(ear.values).filter { $0 > 0 && !(s.sound && $0 == s.lane) && !lockedLane($0, sound: true) }
            if own > 1 {
                let all = low.map(spans) + ears.map(heard)
                guard all.allSatisfy({ some in
                    let x = Self.along(some, s, keep, whole: true)
                    // (room isn't made in the middle of a row, a black hole in it)
                    return !x.stuck && x.off.isEmpty && (s.d < 0 || !some.contains { abs($0.end - s.t) < 2 * e } || !some.contains { abs($0.start - s.t) < 2 * e })
                }) else { continue }
                if low.contains(1), s.d < 0 || spans(1).contains(where: { after($0.start, s) }) { end += s.d }
                for l in low { shift(l) }
            }
            for l in ears {
                let x = Self.along(heard(l), s, keep, whole: true)
                out += x.off
                for id in x.off { ear[id] = -l }   // in the air, until everything lies
                shiftSounds(x.go)
                if x.stuck { Self.aside.stayed.insert(l) }
            }
        }
        Self.aside.gone.formUnion(up.map(\.piece.id) + out)
        for id in out {
            guard let a = sounds.first(where: { $0.id == id }) else { continue }
            var l = 1 - (ear[id] ?? -1)
            while lockedLane(l, sound: true) || sounds.contains(where: { ear[$0.id] == l && $0.start < a.end - e && $0.end > a.start + e }) { l += 1 }
            ear[id] = l
        }
        for (from, p) in up.sorted(by: { ($0.from, $0.piece.start) < ($1.from, $1.piece.start) }) {
            var l = from + 1
            while lockedLane(l) || pic.lanes[l]?.contains(where: { $0.start < p.end - e && $0.end > p.start + e }) == true { l += 1 }
            pic.lanes[l, default: []].append(p)
        }
        if sounds != audio { for k in sounds.indices { sounds[k].lane = ear[sounds[k].id] }; audio = sounds }
        lay(pic, was: now, end: max(0, end))
        // what was seen is still seen
        let long = max(duration, was.duration)
        reach(overlays.filter { $0.start < was.duration || keep.contains($0.id) }.map { keep.contains($0.id) ? $0.end : min($0.end, long) }.max() ?? 0)
        normalizeOverlays()
    }

    /// A change of the clips of V1 that moves what comes after the `places`; the other tracks go along as far as V1 did.
    /// (`but`: the clip whose own start says nothing about them.)
    mutating func rippling(at places: [Double], but: UUID? = nil, _ body: (inout Project) throws -> Void) rethrows {
        let was = self, (lines, sounds, layers) = (captionTracks, audio, overlays)
        try body(&self)
        (captionTracks, audio, overlays) = (lines, sounds, layers)
        let old = was.placedClips, new = Dictionary(placedClips.map { ($0.clip.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        var steps: [Step] = [], so = 0.0
        let places = places.sorted()
        for (k, t) in places.enumerated() {
            let next = k + 1 < places.count ? places[k + 1] : .infinity
            let here = old.first { $0.start >= t - Self.gapMin / 2 && $0.start < next - Self.gapMin / 2 && $0.clip.id != but && new[$0.clip.id] != nil }
            let far = here.map { new[$0.clip.id]! - $0.start } ?? (next == .infinity ? duration - was.duration : so)
            steps.append(Step(t: t, d: far - so))
            so = far
        }
        along(steps, since: was, moved: true)
        tidyGaps()
    }

    // MARK: Taking out

    /// The places things take on their track, those next to each other as one.
    static func places(_ some: [(id: UUID, start: Double, end: Double)], _ ids: Set<UUID>) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = [], held = 0.0, run: (Double, Double)?
        for p in some.sorted(by: { $0.start < $1.start }) {
            if ids.contains(p.id) {
                if let r = run, p.start <= r.1 + gapMin { run = (r.0, max(r.1, p.end)); continue }
                if let r = run, r.1 > r.0 { out.append(r.0...r.1) }
                run = (max(p.start, held), max(p.end, held))
            } else {
                if let r = run, min(r.1, p.start) > r.0 { out.append(r.0...min(r.1, p.start)) }
                run = nil
                held = max(held, p.end)
            }
        }
        if let r = run, r.1 > r.0 { out.append(r.0...r.1) }
        return out
    }

    /// Things out of any track. `close`: what comes after moves up, otherwise their places stay empty. An empty place
    /// itself always closes. `alone`: only on their own tracks.
    mutating func takeOut(_ ids: Set<UUID>, close: Bool, alone: Bool = false) {
        if close, !alone, let gone = rigPlaces(ids) { return cutThrough(gone) }
        // (empty places inside a whole Stack go with it)
        let ids = close ? ids.union(gapsInside(ids)) : ids
        let was = self, pic = picture, ear = soundLanes
        var shut: [(step: Step, from: Double)] = []
        func add(_ r: ClosedRange<Double>, _ lane: Int, _ sound: Bool = false) {
            guard alone || !shut.contains(where: { $0.from < r.upperBound - Self.gapMin && $0.step.t > r.lowerBound + Self.gapMin }) else { return }
            shut.append((Step(t: r.upperBound, d: r.lowerBound - r.upperBound, lane: lane, sound: sound, alone: alone), r.lowerBound))
        }
        for (c, start) in starts where c.isGap && ids.contains(c.id) { add(start...(start + c.duration), 1) }
        for h in holes where ids.contains(h.id) { add(h.range, h.lane, h.sound) }
        if close {
            for l in pic.lanes.keys.sorted() { for r in Self.places(pic.lanes[l]!.map { ($0.id, $0.start, $0.end) }, ids) { add(r, l) } }
            if pic.all.allSatisfy({ !ids.contains($0.id) }), !alone {
                for l in Set(ear.values).sorted() { for r in Self.places(audio.filter { ear[$0.id] == l }.map { ($0.id, $0.start, $0.end) }, ids) { add(r, l, true) } }
            }
        }
        if audio.contains(where: { ids.contains($0.id) }) {
            for k in audio.indices { audio[k].lane = ear[audio[k].id] }
            audio.removeAll { ids.contains($0.id) }
        }
        for k in captionTracks.indices { captionTracks[k].cues.removeAll { ids.contains($0.id) } }
        if pic.all.contains(where: { ids.contains($0.id) }) {
            var new = pic
            for l in new.lanes.keys { new.lanes[l]!.removeAll { ids.contains($0.id) } }
            lay(new)
        }
        along(shut.map(\.step), since: was)
    }

    /// A stretch of the timeline out of every track that isn't locked, pictures and sounds.
    mutating func takeOut(_ r: ClosedRange<Double>, close: Bool) {
        if close, isRigged { return cutThrough([r]) }
        let was = picture, A = canvas.aspect, length = r.upperBound - r.lowerBound, ear = soundLanes
        var pic = was
        for l in was.lanes.keys where !lockedLane(l) {
            pic.lanes[l] = was.lanes[l]!.flatMap { p -> [Piece] in
                // a title over all of it stays one title
                if close, case .layer(let o) = p, !o.kind.isVideo, p.start < r.lowerBound - Self.gapMin, p.end > r.upperBound + Self.gapMin { return [p.sized(p.length - length, leading: false, A)] }
                let some = Board.carved([p], r, A)
                return close ? some.map { $0.start >= r.upperBound - Self.gapMin ? $0.at($0.start - length) : $0 } : some
            }
        }
        if audio.contains(where: { !lockedLane(ear[$0.id] ?? 1, sound: true) && $0.end > r.lowerBound }) {
            for k in audio.indices { audio[k].lane = ear[audio[k].id] }
            audio = audio.flatMap { a -> [AudioItem] in
                lockedLane(a.lane ?? 1, sound: true) ? [a] : a.carved(r).map { var n = $0; if close, n.start >= r.upperBound - 0.001 { n.start -= length }; return n }
            }
        }
        let long = duration
        lay(pic, was: was, end: close ? max(0, long - max(0, min(r.upperBound, long) - r.lowerBound)) : nil)
        // what was seen on a locked track is still seen
        reach(overlays.filter { $0.start < long }.map { min($0.end, long) }.max() ?? 0)
        normalizeOverlays()
    }

    // MARK: Edges

    /// One edge of a thing on a picture track, also of a whole Stack. `close`: the rest of the track follows, otherwise the
    /// edge leaves an empty place or goes over the neighbour.
    mutating func pull(_ id: UUID, leading: Bool, toLength length: Double, close: Bool) {
        guard !stacks.isEmpty else { return pullClip(id, leading: leading, toLength: length, close: close) }
        if stack(named: id) != nil { return pullStack(id, leading: leading, toLength: length, close: close) }
        let was = self
        pullClip(id, leading: leading, toLength: length, close: close)
        if stack(of: id) != nil { pinLayers(since: was) }
    }
    mutating func pullClip(_ id: UUID, leading: Bool, toLength length: Double, close: Bool) {
        if let k = index(id) {
            if close || clips[k].isGap {
                let start = clipStarts[k], long = clips[k].duration, d = clips[k].trimmed(toLength: clips[k].trimLengthRange(leading: leading).clamp(length), leading: leading).duration - long
                // the time that is gone lies at the edge the hand has
                let t = clips[k].isGap || !leading ? (k + 1 < clips.count ? min(clipStarts[k + 1], start + long) : start + long) : start + max(0, -d)
                return rippling(at: [t], but: id) { $0.trim(id, leading: leading, toLength: length, close: true) }
            }
            let was = picture, titles = was.lanes[1]!.filter { if case .layer = $0 { true } else { false } }
            trim(id, leading: leading, toLength: length, close: false)
            // a title lying on V1 gives way like a clip would
            guard let me = placedClips.first(where: { $0.clip.id == id }), titles.contains(where: { $0.start < me.end - Self.gapMin && $0.end > me.start + Self.gapMin }) else { return }
            var new = was
            new.lanes[1] = placedClips.map { .clip($0.clip, at: $0.start) } + Board.carved(titles, me.start...me.end, canvas.aspect)
            return lay(new)
        }
        var pic = picture
        guard let (lane, p) = pic.find(id) else { return }
        var n = p.sized(length, leading: leading, canvas.aspect)
        let d = n.length - p.length
        guard abs(d) > 1e-6 else { return }
        if close, let k = overlays.firstIndex(where: { $0.id == id }) {
            let was = self
            n.start = p.start
            overlays[k] = n.layer(canvas.aspect)
            return along([Step(t: leading ? p.start + max(0, -d) : p.end, d: d, lane: lane)], since: was, keep: [id])
        }
        pic.lanes[lane] = Board.carved(pic.lanes[lane]!.filter { $0.id != id }, n.start...n.end, canvas.aspect) + [n]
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
        // between two cameras the edge lies on more tracks, all of it moves
        if isRigged, rigCamera(a) != nil, rigCamera(a) == rigCamera(b), let y = overlays.first(where: { $0.id == b }), overlays.first(where: { $0.id == a })?.isOff != y.isOff {
            return moveSwitch(at: y.start, to: y.start + cutRange(a, b).clamp(dt))
        }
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
        if copy == nil { Self.hand?.ids.formUnion(ids) }
        if close, copy == nil { takeOut(ids, close: true, alone: true) }
        var pic = copy == nil ? (close ? picture : was) : was
        if copy == nil { for l in pic.lanes.keys { pic.lanes[l]!.removeAll { ids.contains($0.id) } } }
        let whole = copy == nil ? [] : wholeStacks(ids)
        put(mine.map { ($0.lane + u, ($0.piece.at($0.piece.start + d))) }, copy, whole, into: &pic)
        lay(pic, was: was)
        if let copy { stackCopies(of: whole) { .made(from: $0.uuidString, "copy", copy.uuidString) } }
        // (closed up on V1 the video is shorter now than what was in the hand)
        if close { reach(mine.map { $0.piece.end + d }.max() ?? 0) }
    }

    /// `whole`: Stacks that are copied with everything in them. Clips of others are clips of their own then.
    private func put(_ some: [(Int, Piece)], _ copy: UUID?, _ whole: [ClipStack] = [], into pic: inout Board) {
        let held = Set(whole.flatMap(\.clipIDs))
        for (l, p) in some { pic.lanes[l] = Board.carved(pic.lanes[l] ?? [], p.start...p.end, canvas.aspect) }
        for (l, p) in some { pic.lanes[l, default: []].append(copy.map { (held.contains(p.id) ? p : p.alone).copy(.made(from: p.id.uuidString, "copy", $0.uuidString)) } ?? p) }
    }

    /// Room for `length` seconds on these tracks from `t` on, what plays there is cut. The tracks above go along (not
    /// with `alone`). `fill`: an empty place that is there already is used first.
    mutating func room(at t: Double, _ length: Double, on lanes: Set<Int>, alone: Bool = false, fill: Bool = false) -> Board {
        guard let low = lanes.min() else { return picture }
        let e = Self.gapMin / 2
        var pic = picture
        for l in lanes { pic.lanes[l] = (pic.lanes[l] ?? []).flatMap { p -> [Piece] in p.start < t - e && p.end > t + e ? Board.opened([p], at: t, 0, canvas.aspect) : [p] } }
        let next = lanes.compactMap { pic.lanes[$0]?.filter { $0.start >= t - e }.map(\.start).min() }.min()
        let d = fill ? next.map { max(0, t + length - $0) } ?? 0 : length
        guard d > Self.gapMin else { return pic }
        let from = fill ? next ?? t : t
        if alone {
            for l in lanes { pic.lanes[l] = pic.lanes[l]!.map { $0.start >= t - e ? $0.at($0.start + d) : $0 } }
            return pic
        }
        lay(pic)
        let now = self
        along([Step(t: from, d: d, lane: low)], since: now)
        return picture
    }

    /// With gaps closed: things go between the others on their new track, after `prev` or before `next` (nil both: to
    /// its end). The layers of a Stack go with its clips.
    mutating func tuck(_ ids: Set<UUID>, after prev: UUID? = nil, before next: UUID?, on lane: Int, up: Int, copy: UUID? = nil) {
        let whole = wholeStacks(ids).filter { !$0.isLayersOnly }, over = Set(whole.flatMap(\.layerIDs)), was = self
        guard !over.isEmpty else {
            tuckPieces(ids, after: prev, before: next, on: lane, up: up, copy: copy)
            if let copy { stackCopies(of: whole) { .made(from: $0.uuidString, "copy", copy.uuidString) } }
            return
        }
        func name(_ id: UUID) -> UUID { copy.map { .made(from: id.uuidString, "copy", $0.uuidString) } ?? id }
        tuckPieces(ids.subtracting(over), after: prev, before: next, on: lane, up: up, copy: copy)
        let lanes = was.overlayLanes
        for s in whole {
            guard let c = s.clipIDs.first(where: { id in was.clips.contains { $0.id == id && !$0.isGap } }), let a = was.clipStart(at: c), let b = clipStart(at: name(c)) else { continue }
            for o in was.overlays where s.layerIDs.contains(o.id) {
                guard case .layer(var n) = copy == nil ? .layer(o) : Piece.layer(o).copy(name(o.id)) else { continue }
                n.start = max(0, o.start + b - a)
                overlays.removeAll { $0.id == n.id }
                bring(n, lane: lanes[o.id] ?? 2)
            }
        }
        if copy != nil { stackCopies(of: whole, name) }
    }
    private func gapsInside(_ ids: Set<UUID>) -> Set<UUID> {
        stacks.isEmpty ? [] : Set(stacks.filter { s in let own = clips.filter { s.clipIDs.contains($0.id) && !$0.isGap }; return !own.isEmpty && own.allSatisfy { ids.contains($0.id) } }.compactMap(stackRange).flatMap { clips[$0].filter(\.isGap).map(\.id) })
    }
    private func clipStart(at id: UUID) -> Double? { index(id).map { clipStarts[$0] } }
    private mutating func tuckPieces(_ ids: Set<UUID>, after prev: UUID? = nil, before next: UUID?, on lane: Int, up: Int, copy: UUID? = nil) {
        let was = picture
        let mine = was.lanes.flatMap { l, some in some.filter { ids.contains($0.id) }.map { (lane: l, piece: $0) } }
        guard let from = mine.map(\.piece.start).min(), let to = mine.map(\.piece.end).max(), let low = mine.map(\.lane).min(),
              copy != nil || ![prev, next].contains(where: { $0.map(ids.contains) ?? false }) else { return }
        let u = max(up, 1 - low)
        if copy == nil { Self.hand?.ids.formUnion(ids) }
        if copy == nil, u == 0, was.lanes[1]?.allSatisfy({ if case .clip = $0 { true } else { false } }) == true, mine.allSatisfy({ if case .clip = $0.piece { true } else { false } }) {
            let ids = ids.union(gapsInside(ids)), rest = clips.filter { !ids.contains($0.id) }
            var to: UUID? = next
            if let p = prev, let k = rest.firstIndex(where: { $0.id == p }) { to = k + 1 < rest.count ? rest[k + 1].id : nil }
            reorder(ids, before: to)
            return tidyGaps()
        }
        if copy == nil { takeOut(ids, close: true, alone: true) }
        let some = picture.lanes[lane] ?? []
        // (one question after another: in one line it takes the compiler seconds)
        var t: Double = some.map(\.end).max() ?? 0
        if let n = next, let p = some.first(where: { $0.id == n }) { t = p.start }
        if let n = prev, let p = some.first(where: { $0.id == n }) { t = p.end }
        let whole = copy == nil ? [] : wholeStacks(ids.union(stacks.flatMap(\.layerIDs)))
        var pic = room(at: t, to - from, on: Set(mine.map { $0.lane + u }), alone: true)
        put(mine.map { ($0.lane + u, $0.piece.at(t + $0.piece.start - from)) }, copy, whole, into: &pic)
        lay(pic, was: was)
    }

    /// Copied things put down at `t`, every one on the track it came from. `insert`: the rest makes room (`fill`: only
    /// as much as is missing). `whole`: Stacks they made up where they were copied.
    mutating func paste(_ some: [(lane: Int, piece: Piece)], _ whole: [ClipStack] = [], at t: Double, insert: Bool, fill: Bool = false, copy: UUID) {
        guard let from = some.map(\.piece.start).min(), let to = some.map(\.piece.end).max() else { return }
        var pic = insert ? room(at: t, to - from, on: Set(some.map(\.lane)), fill: fill) : picture
        put(some.map { ($0.lane, $0.piece.at(t + $0.piece.start - from)) }, copy, whole, into: &pic)
        lay(pic)
        stackCopies(of: whole) { .made(from: $0.uuidString, "copy", copy.uuidString) }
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
        // (the end is behind the last clip, not behind the empty place where only music plays on)
        let at = before.flatMap { id in rest.firstIndex { $0.id == id } } ?? rest.count - (rest.last?.isGap == true ? 1 : 0)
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
        let length = new.reduce(0) { $0 + $1.duration }
        guard length > Self.gapMin else { return }
        // (the playhead stands on frames, a cut made by the words doesn't: right next to a cut is on it)
        let edges = (picture.lanes[lane] ?? []).flatMap { [$0.start, $0.end] }
        let t = edges.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) < 0.021 ? $0 : nil } ?? max(0, t)
        var pic = insert ? room(at: t, length, on: [lane]) : picture
        var at = t, some: [(Int, Piece)] = []
        for var c in new { c.cut = nil; some.append((lane, .clip(c, at: at))); at += c.duration }
        put(some, nil, into: &pic)
        lay(pic)
    }

    /// A layer on this track, or on the nearest free one above it.
    mutating func bring(_ o: Overlay, lane: Int) {
        var pic = picture
        put([(freeLane(from: lane, o.start...max(o.start, o.end)), .layer(o))], nil, into: &pic)
        lay(pic)
    }
    /// The nearest track from `n` up with nothing there. (Pictures over the video never go to V1.)
    func freeLane(from n: Int, _ r: ClosedRange<Double>) -> Int {
        let pic = picture
        var l = max(2, n)
        while lockedLane(l) || pic.lanes[l]?.contains(where: { $0.start < r.upperBound - Self.gapMin && $0.end > r.lowerBound + Self.gapMin }) == true { l += 1 }
        return l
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
    struct Joint {
        var id: UUID; var lane: Int; var time: Double; var cut: CutTransition?; var before: Clip; var after: Clip
        /// Where the second clip starts, `time` is the middle of what they share.
        var start: Double
        /// From where to where the transition is seen.
        var span: ClosedRange<Double>? {
            guard cut != nil else { return nil }
            let s = Project.cutShape(cut, before, after)
            return (start - s.head)...(start + s.shrink + s.tail)
        }
    }
    var joints: [Joint] {
        let A = canvas.aspect
        return picture.lanes.sorted { $0.key < $1.key }.flatMap { l, some in
            zip(some, some.dropFirst()).compactMap { a, b in
                guard b.start <= a.end + Self.gapMin, let x = a.clip(A), let y = b.clip(A) else { return nil }
                return Joint(id: b.id, lane: l, time: (max(b.start, min(a.end, b.end)) + b.start) / 2, cut: b.cut, before: x, after: y, start: b.start)
            }
        }
    }

    /// A cut that is picked itself, not the things on its two sides, has an id of its own.
    static func mark(cutBefore id: UUID) -> UUID { .made(from: "cut", id.uuidString) }
    /// What touches at the start of this thing on its track.
    func cut(before id: UUID) -> (before: Piece, after: Piece, lane: Int)? {
        guard let (l, _) = picture.find(id), case let some = picture.lanes[l]!, let k = some.firstIndex(where: { $0.id == id }), k > 0, some[k].start <= some[k - 1].end + Self.gapMin else { return nil }
        return (some[k - 1], some[k], l)
    }

    /// How much of the empty place behind a clip of V1 is really empty (a title can lie there).
    func emptyBehind(_ k: Int) -> Double {
        guard k + 1 < clips.count, clips[k + 1].isGap else { return 0 }
        let start = clipStarts[k + 1], long = clips[k + 1].duration
        guard mixed else { return long }
        return min(long, max(0, (picture.lanes[1]!.first { $0.start >= start - Self.gapMin }?.start ?? .infinity) - start))
    }
    mutating func use(_ d: Double, ofGap k: Int) {
        clips[k].outPoint -= min(d, clips[k].outPoint)
        if clips[k].outPoint < Self.gapMin { clips.remove(at: k) }
    }

    /// Slower or faster on any track. Slower: an empty place behind it is used first, then what comes after makes room.
    /// Faster: an empty place stays, or everything moves up (`close`).
    mutating func setSpeed(_ ids: [UUID], _ v: Double, close: Bool = false) throws {
        retime(ids, close: close) { c in
            c.speed = min(max(v, 0.1), 100)
            c.speedCurve = nil
        }
    }
    /// The same for any change of how fast a clip goes (a curve).
    mutating func retime(_ ids: [UUID], close: Bool, _ body: (inout Clip) -> Void) {
        for id in ids {
            if let k = index(id) {
                let start = clipStarts[k], long = clips[k].duration, t = k + 1 < clips.count ? min(clipStarts[k + 1], start + long) : start + long
                let empty = emptyBehind(k)
                rippling(at: [t]) { q in
                    body(&q.clips[k])
                    let d = q.clips[k].duration - long, next = k + 1 < q.clips.count ? k + 1 : nil
                    if let next, q.clips[next].isGap {
                        if d > 0 { q.use(min(d, empty), ofGap: next) } else if !close { q.clips[next].outPoint -= d }
                    } else if let next, d < -Self.gapMin, !close {
                        var g = Clip.gap(-d)
                        g.id = .made(from: "gap", id.uuidString, String(d))
                        q.clips[next].cut = nil
                        q.clips.insert(g, at: next)
                    }
                }
            } else if let (lane, p) = picture.find(id) {
                let was = self, next = picture.lanes[lane]!.map(\.start).filter { $0 >= p.end - Self.gapMin }.min()
                guard let i = overlays.firstIndex(where: { $0.id == id }), var c = overlays[i].asClip(canvas: canvas.aspect) else { continue }
                body(&c)
                overlays[i] = Overlay.of(c, at: p.start, canvas: canvas.aspect, was: overlays[i])
                let d = overlays[i].duration - p.length, push = close && d < 0 ? d : next.map { max(0, overlays[i].end - $0) } ?? 0
                if abs(push) > 1e-6 { along([Step(t: next ?? p.end, d: push, lane: lane)], since: was, keep: [id]) } else { lay(picture, was: was.picture) }
            }
        }
    }

    /// The transition into a clip. It plays over the footage past the cut; as much of it as the two clips don't have
    /// they give from what is seen, and the rest of the timeline moves up by that. The same on every track.
    mutating func setCut(_ id: UUID, _ c: CutTransition?) throws {
        if let k = index(id) { return try rippling(at: [clipStarts[k]]) { try $0.apply(.transition(clip: id, c)) } }
        let A = canvas.aspect, pic = picture
        guard let (lane, b) = pic.find(id), let i = overlays.firstIndex(where: { $0.id == id }) else { return }
        let some = pic.lanes[lane]!, a = some.last { $0.start < b.start && $0.end >= b.start - Self.gapMin }
        var missing = 0.0
        if let c, let a, let x = a.clip(A), let y = b.clip(A) { missing = Self.cutShape(c, x, y).shrink }
        guard missing > 0.01, let a, let j = overlays.firstIndex(where: { $0.id == a.id }),
              let head = a.part(from: 0, to: a.length - missing / 2, A), var tail = b.part(from: missing / 2, to: b.length, A) else {
            return editClips([id]) { $0.cut = c }
        }
        let was = self
        tail.start = b.start - missing / 2
        overlays[j] = head.layer(A)
        overlays[i] = tail.layer(A)
        editClips([id]) { $0.cut = c }
        along([Step(t: b.start, d: -missing, lane: lane)], since: was, keep: [id])
    }

    // MARK: Sounds

    /// New sounds. `lane` nil: the first track that is free there.
    mutating func bringSounds(_ new: [AudioItem], lane: Int? = nil) {
        guard let lane else {
            for var n in new {
                let l = freeSoundLane(n.start...max(n.start, n.end))
                // (a locked track in the way: the others keep their places, too)
                if (1..<max(2, l)).contains(where: { lockedLane($0, sound: true) }) { keepSoundLanes(); n.lane = l }
                audio.append(n)
                sortIn([n.id])
            }
            return
        }
        keepSoundLanes()
        putSounds(new.map { var a = $0; a.lane = lane; return a })
    }

    /// Sounds once more right after themselves on their track, like clips: an empty place first, then the rest makes room.
    mutating func double(_ ids: Set<UUID>, _ name: (UUID) -> UUID) {
        guard !ids.isEmpty else { return }
        let ear = soundLanes, mine = audio.filter { ids.contains($0.id) }
        keepSoundLanes()
        for l in Set(mine.compactMap { ear[$0.id] }) {
            let some = mine.filter { ear[$0.id] == l }, from = some.map(\.start).min()!, end = some.map(\.end).max()!
            let next = audio.filter { $0.lane == l && $0.start >= end - 0.001 }.map(\.start).min() ?? .infinity, push = max(0, end + end - from - next)
            for k in audio.indices where audio[k].lane == l && audio[k].start >= end - 0.001 { audio[k].start += push }
            audio += some.map { a in var n = a; n.id = name(a.id); n.lane = l; n.start += end - from; return n }
        }
    }

    private mutating func keepSoundLanes() {
        let now = soundLanes
        for k in audio.indices { audio[k].lane = now[audio[k].id] }
    }
    /// The first sound track with nothing on it there.
    func freeSoundLane(_ r: ClosedRange<Double>) -> Int {
        let ear = soundLanes
        var l = 1
        while lockedLane(l, sound: true) || audio.contains(where: { ear[$0.id] == l && $0.start < r.upperBound - 0.001 && $0.end > r.lowerBound + 0.001 }) { l += 1 }
        return l
    }

    /// How far these can go a track up or down (`way` 1 or -1) at the same moment, over nothing and past locked
    /// tracks. nil: there is no free track that way.
    func nearest(_ ids: Set<UUID>, way: Int) -> Int? {
        let pic = picture, ear = soundLanes, e = Self.gapMin / 2
        let pics = pic.lanes.flatMap { l, some in some.filter { ids.contains($0.id) }.map { (l, $0.start, $0.end) } }
        let some = pics.isEmpty ? audio.filter { ids.contains($0.id) }.map { (ear[$0.id] ?? 1, $0.start, $0.end) } : pics
        // sounds are numbered from the top down
        let sound = pics.isEmpty, step = sound ? -way : way, top = sound ? ear.values.max() ?? 1 : pic.top
        guard let low = some.map(\.0).min(), let high = some.map(\.0).max() else { return nil }
        func free(_ l: Int, _ a: Double, _ b: Double) -> Bool {
            if l < 1 || lockedLane(l, sound: sound) { return false }
            if sound { return !audio.contains { ear[$0.id] == l && !ids.contains($0.id) && $0.start < b - e && $0.end > a + e } }
            return !(pic.lanes[l] ?? []).contains { !ids.contains($0.id) && $0.start < b - e && $0.end > a + e }
        }
        // alone on the last track: a new one behind it would be the same again
        let rest = sound ? audio.contains { ear[$0.id] == high && !ids.contains($0.id) } : (pic.lanes[high] ?? []).contains { !ids.contains($0.id) }
        let far = step < 0 ? low - 1 : low == top && !rest ? 0 : top + 1 - high
        return (1..<(far + 1)).first { k in some.allSatisfy { free($0.0 + step * k, $0.1, $0.2) } }.map { $0 * step }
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
            audio = audio.flatMap { a in a.lane == n.lane ? a.carved(n.start...max(n.start, n.end)) : [a] }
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
        let empty = holes.filter { t.locked.contains(Self.name($0.lane, sound: $0.sound)) }.map(\.id)
        let shut = Set(pics).union(sounds).union(empty).union(t.locked.contains("V1") ? clips.filter(\.isGap).map(\.id) : [])
        // (a Stack with something on a locked track can't be moved as a whole)
        return shut.union(stacks.filter { !members($0).isDisjoint(with: shut) }.map(\.id))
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

    /// The name a person gives to a track. nil or nothing: it is called by what is on it again.
    mutating func call(track: String, _ name: String?) {
        var t = tracks ?? TrackSwitches()
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        t.names[track] = n.isEmpty ? nil : String(n.prefix(40))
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
        // (one between others with nothing on it is still there)
        let top = max(1, lane.values.max() ?? 1), low = max(1, sounds.values.max() ?? 1)
        let there = Set((1...top).map { Self.name($0) } + (1...low).map { Self.name($0, sound: true) })
        t.hidden.removeAll { !there.contains($0) }
        t.silent.removeAll { !there.contains($0) }
        t.alone.removeAll { !there.contains($0) }
        t.locked.removeAll { !there.contains($0) }
        t.names = t.names.filter { n, _ in
            guard let k = Int(n.dropFirst()) else { return false }
            return n.hasPrefix("V") ? k <= top : n.hasPrefix("T") ? k <= captionTracks.count : k <= low
        }
        // (one with nothing on it can't play alone: the others would go silent for no reason that is seen)
        let full = Set(lane.values.map { Self.name($0) } + sounds.values.map { Self.name($0, sound: true) } + (clips.allSatisfy(\.isGap) ? [] : ["V1"]))
        let alone = !full.isDisjoint(with: t.alone)
        func quiet(_ n: String) -> Bool { t.silent.contains(n) || alone && !t.alone.contains(n) }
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
