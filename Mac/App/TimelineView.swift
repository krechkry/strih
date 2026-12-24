import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

struct TimelineHost: NSViewRepresentable {
    let s: Session
    func makeNSView(context: Context) -> TimelineView { TimelineView(s) }
    func updateNSView(_ v: TimelineView, context: Context) {}
}

/// The timeline: pictures on V1, V2, V3 from the line up, sounds on A1, A2 from it down, captions on top. Every picture
/// track is the same. The person sees names by what is on them (`Sorts`). Drawn with layers for what is seen and nothing for the rest, so it stays quick with hundreds of
/// clips.
@MainActor
final class TimelineView: NSView {
    let s: Session
    static let head: CGFloat = 150, ruler: CGFloat = 26, edge: CGFloat = 8, pad: CGFloat = 9, between = CGFloat(Lanes.between)

    enum Kind: Hashable {
        case words(Int), pic(Int), sound(Int)
        var isPic: Bool { if case .pic = self { true } else { false } }
        var isSound: Bool { if case .sound = self { true } else { false } }
        var lane: Int { switch self { case .words(let n), .pic(let n), .sound(let n): n } }
        /// What the track is called inside: its switches, its height and a name by hand are kept by it.
        var key: String { switch self { case .words(let n): "T\(n + 1)"; case .pic(let n): Project.name(n); case .sound(let n): Project.name(n, sound: true) } }
    }
    /// `y`: with its side not scrolled (see `top`). `name`: as the person sees it, `tint`: the color of what is on it.
    struct Row { var kind: Kind; var y: CGFloat; var h: CGFloat; var locked = false, name = "", tint: NSColor? }
    /// What a thing is and so how it looks.
    enum Thing { case gap, clip(Clip), layer(Overlay), words(String, off: Bool), sound(AudioItem), stack(StackBlock) }
    /// `owner`: the closed Stack it is a floor of, a click on it means the Stack.
    struct Item {
        var id: UUID, row: Int, start: Double, end: Double, kind: Kind, thing: Thing
        var owner: UUID?
        var whole: UUID { owner ?? id }
        var stack: StackBlock? { if case .stack(let x) = thing { x } else { nil } }
        var isGap: Bool { if case .gap = thing { true } else { false } }
        var clip: Clip? { if case .clip(let c) = thing { c } else { nil } }
    }

    private(set) var rows: [Row] = []
    private(set) var items: [Item] = []
    /// Clips that aren't seen by themselves, in the block of their closed Stack.
    private var inBlock: [UUID: UUID] = [:]
    /// Frames of the Stacks and their signs, to click on.
    private var wraps: [UUID: StackFrame] = [:], signs: [(id: UUID, frame: CGRect)] = []
    private var kinds: [Kind] = [], lockedRows: Set<Kind> = []
    /// What a drag shows before it is let go. Nothing else on the timeline moves. `y`: another track.
    private struct Held { var start: Double, end: Double, y: CGFloat? = nil, h: CGFloat? = nil }
    private var held: [UUID: Held] = [:]
    /// The originals stay where they are and copies move.
    private var copying = false
    private(set) var px = 80.0
    private(set) var ox: CGFloat = -TimelineView.pad
    /// How far the pictures (up to 0) and the sounds (from 0) are scrolled, every side by itself.
    private var oy: CGFloat = 0, oz: CGFloat = 0
    /// The line between them, and the heights of the tracks that have none of their own.
    private(set) var split: CGFloat = 100
    private var fit0 = Lanes(top: 26, bottom: 286, pics: .init(lanes: [1], rest: Lanes.over), sounds: .init(lanes: [1], rest: Lanes.under))
    private var kept: Double?, tallness: CGFloat = 0
    /// What everything is, and what the tracks are called by it.
    private var sorts = Sorts()
    /// Tracks with something on them, and those of pictures with shots or photos, not only texts.
    private var full: Set<Kind> = [], filmed: Set<Int> = []
    /// How far the captions make room for a new track of pictures under them, while something is carried to it.
    private var lift: CGFloat = 0
    /// Clips without a sound of their own whose sound lies elsewhere on the timeline.
    private var apart: Set<UUID> = []
    private var fitted = false
    /// How wide it was the last time.
    private var laid = 0.0
    /// The person hasn't zoomed: the whole video stays in sight as it grows or gets short.
    private var whole = true

    private let board = CALayer(), bands = CALayer(), upper = CALayer(), lower = CALayer(), top = CALayer(), divide = CALayer()
    /// Clips of the picture tracks. Transitions, cuts and the button on them lie over all of them.
    private let films = CALayer(), frames = CALayer()
    /// Where each side is scrolled, when not all of its tracks fit.
    private let bars = [CALayer(), CALayer()]
    private let rulerLayer = RulerLayer(), playhead = CALayer(), knob = CAShapeLayer(), snapLine = CALayer(), dropLine = CALayer(), marked = CALayer(), lasso = CALayer(), fresh = CALayer(), cutLine = CALayer(), voice = VoiceBand(), tempo = TempoGrid()
    private var boxes: [UUID: Box] = [:]
    private let joins = CALayer(), plus = JoinButton(), ghost = CALayer(), slipLine = CALayer(), slipPill = SlipPill()
    private var joinBands: [JoinBand] = []
    /// Transitions as they lie on the cuts, to take hold of, and the button on a picked cut without one.
    private var joinSpots: [(id: UUID, frame: CGRect)] = []
    private var plusSpot: (id: UUID, frame: CGRect, small: Bool)?
    private var joints: [Project.Joint] = [], spans: [(joint: Project.Joint, span: ClosedRange<Double>)] = []
    /// Keyframes that are seen, to take hold of.
    private var keySpots: [KeySpot] = []
    struct KeySpot { var owner: UUID, id: UUID, at: Double, place: CGPoint }
    private let heads: TrackHeads
    /// The parts of the video, when it has some. The tracks begin under it.
    let strip: PartsStrip
    private var roof: CGFloat { Self.ruler + (p.parts == nil ? 0 : PartsStrip.high) }
    private let bubble = Bubble(), lengthField = LengthField()
    private var bag: Set<AnyCancellable> = []
    private var dirty = false, unnamed = false

    init(_ s: Session) {
        self.s = s
        heads = TrackHeads(s)
        strip = PartsStrip(s)
        super.init(frame: .zero)
        wantsLayer = true
        layer!.masksToBounds = true
        for l in [board, bands, upper, lower, films, frames, joins, divide, top, snapLine, dropLine, marked, playhead, lasso, fresh, cutLine] { l.actions = Box.still }
        board.masksToBounds = true
        layer!.addSublayer(board)
        board.addSublayer(bands)
        board.addSublayer(marked)
        board.addSublayer(fresh)
        board.addSublayer(tempo.lines)
        // (each side ends at the line, what is scrolled doesn't go over it)
        for l in [upper, lower] { l.masksToBounds = true; board.addSublayer(l) }
        for l in [films, frames, joins, cutLine, plus] as [CALayer] { upper.addSublayer(l) }
        lower.addSublayer(voice)
        board.addSublayer(divide)
        for l in bars { l.actions = Box.still; l.cornerRadius = 1.5; l.isHidden = true; board.addSublayer(l) }
        board.addSublayer(rulerLayer)
        board.addSublayer(tempo.notches)
        board.addSublayer(top)
        for l in [slipLine, ghost, snapLine, dropLine, playhead, lasso, slipPill] as [CALayer] { top.addSublayer(l) }
        for l in [ghost, slipLine] { l.actions = Box.still; l.isHidden = true }
        ghost.cornerRadius = 5
        ghost.borderWidth = 1.5
        cutLine.cornerRadius = 1.5
        playhead.addSublayer(knob)
        knob.actions = Box.still
        snapLine.isHidden = true; dropLine.isHidden = true; lasso.isHidden = true; fresh.isHidden = true
        lasso.borderWidth = 1
        fresh.cornerRadius = 5
        fresh.borderWidth = 1
        heads.clipsToBounds = true
        heads.timeline = self
        addSubview(heads)
        addSubview(strip)
        strip.guide = { [weak self] in self?.showSnap($0) }
        addSubview(bubble)
        bubble.isHidden = true
        addSubview(lengthField)
        s.zoom.view = self
        s.stage.ticks.append { [weak self] t in self?.tick(t) }
        ThumbnailCache.shared.objectWillChange.sink { [weak self] in self?.later(names: false) }.store(in: &bag)
        WaveformCache.shared.objectWillChange.sink { [weak self] in self?.later() }.store(in: &bag)
        BeatCache.shared.objectWillChange.sink { [weak self] in self?.later() }.store(in: &bag)
        registerForDraggedTypes([.fileURL, .string])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Timeline")
        watch()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    /// Draws again when anything it shows changes.
    private func watch() {
        withObservationTracking {
            _ = (s.p, s.picked, s.range, s.snapping, s.closeGaps)
            _ = (s.pickedKeys, s.allKeys, s.slipping, s.openStacks, Grants.shared.bad, TrackLook.shared.pictures, AtHand.shared.shots)
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self else { return }; SelfDrive.timed("drawing") { self.watch() } } }
        }
        refresh()
    }
    /// `names`: something was heard, a sound may be another kind than it seemed.
    private func later(names: Bool = true) {
        if names { unnamed = true }
        guard !dirty else { return }
        dirty = true
        DispatchQueue.main.async { MainActor.assumeIsolated { self.dirty = false; if self.unnamed, self.drag == nil { self.unnamed = false; self.name() }; self.place() } }
    }

    // MARK: What is where

    var p: Project { s.p }
    private func x(_ t: Double) -> CGFloat { CGFloat(t * px) - ox }
    private func time(_ x: CGFloat) -> Double { Double(x + ox) / px }
    private var wide: CGFloat { max(1, bounds.width - Self.head) }
    /// The end of the last thing on it.
    private var length: Double { items.map(\.end).max() ?? 0 }

    func refresh() {
        let p = p, A = p.canvas.aspect, pic = p.picture, sounds = p.soundLanes
        kinds = p.captionTracks.indices.filter { !p.captionTracks[$0].cues.isEmpty }.map { .words($0) }
        kinds += (1...pic.top).reversed().map { .pic($0) }
        kinds += (1...max(1, sounds.values.max() ?? 1)).map { .sound($0) }
        lockedRows = p.tracks.map { t in Set(kinds.filter { t.locked.contains($0.key) }) } ?? []
        for a in p.audio where a.beatsOn == true { _ = BeatCache.shared.beats(a.file) }
        let row = Dictionary(uniqueKeysWithValues: kinds.enumerated().map { ($1, $0) })
        var out: [Item] = []
        // closed Stacks: their clips are one block, their layers are drawn where they lie and belong to it
        let shut = p.stacks.filter { !s.openStacks.contains($0.id) }
        var floors: [UUID: UUID] = [:], blocks: [StackBlock] = []
        inBlock = [:]
        for x in shut {
            for id in x.layerIDs { floors[id] = x.id }
            guard let b = StackBlock(x, p) else { continue }
            blocks.append(b)
            for id in x.clipIDs { inBlock[id] = x.id }
        }
        for k in p.captionTracks.indices {
            guard let r = row[.words(k)] else { continue }
            let off = p.captionTracks[k].isOff
            for q in p.captionTracks[k].cues { out.append(Item(id: q.id, row: r, start: q.start, end: q.end, kind: .words(k), thing: .words(q.text, off: off || q.disabled == true))) }
        }
        for (l, some) in pic.lanes {
            guard let r = row[.pic(l)] else { continue }
            for q in some where inBlock[q.id] == nil {
                let thing: Thing = q.clip(A).map { .clip($0) } ?? { if case .layer(let o) = q { .layer(o) } else { .gap } }()
                out.append(Item(id: q.id, row: r, start: q.start, end: q.end, kind: .pic(l), thing: thing, owner: floors[q.id]))
            }
        }
        for b in blocks { if let x = p.stack(named: b.id), let t = p.stackTime(x) { out.append(Item(id: b.id, row: row[.pic(1)]!, start: t.start, end: t.start + b.length, kind: .pic(1), thing: .stack(b))) } }
        // empty places: nothing to see, but they can be picked and closed
        let mixed = p.mixed
        for (c, start) in p.starts where c.isGap && !mixed && inBlock[c.id] == nil { out.append(Item(id: c.id, row: row[.pic(1)]!, start: start, end: start + c.duration, kind: .pic(1), thing: .gap)) }
        for h in p.holes where !(h.lane == 1 && !h.sound && blocks.contains { b in out.contains { $0.id == b.id && $0.start < h.range.lowerBound + 0.001 && $0.end > h.range.upperBound - 0.001 } }) { let k = h.sound ? Kind.sound(h.lane) : .pic(h.lane); if let r = row[k] { out.append(Item(id: h.id, row: r, start: h.range.lowerBound, end: h.range.upperBound, kind: k, thing: .gap)) } }
        for a in p.audio { let k = Kind.sound(sounds[a.id] ?? 1); if let r = row[k] { out.append(Item(id: a.id, row: r, start: a.start, end: a.end, kind: k, thing: .sound(a))) } }
        items = out.sorted { ($0.row, $0.isGap ? 0 : 1, $0.start) < ($1.row, $1.isGap ? 0 : 1, $1.start) }
        // (transitions inside of a closed Stack aren't in the way)
        joints = p.joints.filter { inBlock[$0.id] == nil || inBlock[$0.id] != inBlock[$0.before.id] }
        spans = joints.compactMap { j in j.span.map { (j, $0) } }
        var lanes: [UUID: Int] = [:]
        for (l, some) in pic.lanes { for q in some { lanes[q.id] = l } }
        for b in blocks { lanes[b.id] = 1 }
        let was = where_
        where_ = (lanes, sounds)
        full = Set(items.filter { !$0.isGap }.map(\.kind))
        if !s.heights.isEmpty || !past.isEmpty {
            func on(_ w: (pics: [UUID: Int], ear: [UUID: Int])) -> [UUID: String] { w.pics.mapValues { Project.name($0) }.merging(w.ear.mapValues { Project.name($0, sound: true) }) { a, _ in a } }
            follow(on(was), on(where_))
        }
        // (somebody else has the sound of a clip: it was taken out of it, or microphones recorded it)
        let mics = p.rig?.parts.contains { $0.isMic } == true
        apart = Set(items.filter { i in
            guard let c = i.clip, c.volume < 0.0005 else { return false }
            return mics || p.audio.contains { $0.file == c.mediaFile && min($0.end, i.end) - max($0.start, i.start) > 0.05 }
        }.map(\.id))
        sorts = p.sorts(lanes: lanes, ear: sounds)
        filmed = Set(items.filter { $0.kind.isPic && !$0.isGap && [.video, .pictures].contains(sorts.of[$0.id] ?? .video) }.map(\.kind.lane))
        stack()
        label()
        // (what was put on another track or came new has to be seen there)
        if !was.pics.isEmpty || !was.ear.isEmpty {
            let gone = s.picked.filter { id in lanes[id].map { $0 != was.pics[id] } ?? sounds[id].map { $0 != was.ear[id] } ?? false }
            reveal(Set(items.filter { gone.contains($0.id) }.map(\.row)))
        }
        if let h = hover, item(h) == nil { hover = nil }
        if bounds.width > 200, !items.isEmpty {
            let part = length * px / Double(max(1, wide))
            if !fitted || (whole && (part > 1 || part < 0.45)) { fitted = true; fit() }
        }
        clampScroll()
        s.zoom.set(px)
        place()
    }

    /// Heights by hand go with what is on their track. A step back brings back also those that ended with it.
    private func follow(_ was: [UUID: String], _ now: [UUID: String]) {
        guard was != now else { return }
        let old = s.heights
        if let k = past.lastIndex(where: { $0.new == old && $0.on == now }) { s.heights = past[k].old; return }
        let new = Lanes.follow(old, was: was, now: now, tracks: Set(kinds.map(\.key)))
        guard new != old else { return }
        past = past.suffix(9) + [(was, old, new)]
        s.heights = new
    }
    private var past: [(on: [UUID: String], old: [String: Double], new: [String: Double])] = []

    /// Which track everything lies on.
    private var where_: (pics: [UUID: Int], ear: [UUID: Int]) = ([:], [:])
    /// The names and the colors of the tracks. (Somebody may have listened to a sound only now: it can be music after all.)
    private func name() {
        sorts = p.sorts(lanes: where_.pics, ear: where_.ear)
        label()
    }
    private func label() {
        for k in rows.indices {
            let kind = rows[k].kind, by = sorts.most[kind.key]
            rows[k].name = switch kind {
            case .words(let n): p.tracks?.names[kind.key] ?? TrackKind.titles.name + (n == 0 ? "" : " \(n + 1)")
            case .pic(let n): sorts.name(n)
            case .sound(let n): sorts.name(n, sound: true)
            }
            rows[k].tint = if case .words = kind { Ink.kind(.titles) } else { by.map { Ink.kind($0, gif: $0 == .texts && sorts.marks.contains(kind.key)) } }
        }
    }

    /// The tracks from the line up and down. Without heights set by hand they fit themselves to the room.
    private func stack() {
        let look = TrackLook.shared, words = kinds.count { !$0.isPic && !$0.isSound }
        func side(_ sound: Bool) -> Lanes.Side {
            let lanes = kinds.filter { sound ? $0.isSound : $0.isPic }.map(\.lane).sorted()
            var own: [Int: Double] = [:]
            for l in lanes { own[l] = s.heights[Project.name(l, sound: sound)] }
            let bare = Set(lanes.filter { l in !full.contains(sound ? .sound(l) : .pic(l)) || !sound && !filmed.contains(l) }), captions = Double(words) * (Lanes.words + Lanes.between) + (words > 0 ? 2 : 0)
            return .init(lanes: lanes, common: sound ? look.sound : look.pic, own: own, thin: bare, main: sound || bare.contains(1) ? nil : 1, usual: sound ? Lanes.sound : Lanes.pic, rest: sound ? Lanes.under : Lanes.over + captions, spare: sound ? 0 : Lanes.over - 6)
        }
        let pics = side(false), sounds = side(true)
        fit0 = Lanes(top: Double(roof), bottom: Double(bounds.height), pics: pics, sounds: sounds, part: s.line, kept: kept)
        if bounds.height > 100 { kept = fit0.home }
        split = CGFloat(fit0.line)
        s.zoom.set(pic: fit0.pic, sound: fit0.sound)
        func made(_ k: Kind, _ y: CGFloat, _ h: Double) -> Row {
            let old = rows.first { $0.kind == k }
            return Row(kind: k, y: y, h: CGFloat(h), locked: lockedRows.contains(k), name: old?.name ?? "", tint: old?.tint)
        }
        var up: [Row] = [], down: [Row] = [], y = split - CGFloat(Lanes.gap), z = split + CGFloat(Lanes.gap)
        for k in kinds.reversed() where !k.isSound {
            if !k.isPic, up.last?.kind.isPic == true { y -= 2 }   // captions a little apart
            let h = k.isPic ? pics.high(k.lane, fit0.pic) : Lanes.words
            y -= CGFloat(h)
            up.append(made(k, y, h))
            y -= Self.between
        }
        for k in kinds where k.isSound {
            let h = sounds.high(k.lane, fit0.sound)
            down.append(made(k, z, h))
            z += CGFloat(h) + Self.between
        }
        rows = up.reversed() + down
    }
    /// Where a track is on the screen.
    func top(_ r: Row) -> CGFloat { r.y - (r.kind.isSound ? oz : oy) - (r.kind.isPic || r.kind.isSound ? 0 : lift) }
    /// Scrolls each side only as much as it takes to see these tracks whole, the ones close to the line first.
    private func reveal(_ some: Set<Int>) {
        for r in some.map({ rows[$0] }).sorted(by: { $0.kind.lane > $1.kind.lane }) where r.kind.isPic || r.kind.isSound {
            let f = side(r.kind.isSound).insetBy(dx: 0, dy: 3)
            var by: CGFloat = 0
            if top(r) + r.h > f.maxY { by = top(r) + r.h - f.maxY }
            if top(r) - by < f.minY { by = top(r) - f.minY }
            if r.kind.isSound { oz += by } else { oy += by }
        }
    }
    /// The part of the timeline where the pictures or the sounds are.
    private func side(_ sound: Bool) -> CGRect {
        sound ? CGRect(x: 0, y: split + 1, width: wide, height: max(0, bounds.height - split - 1)) : CGRect(x: 0, y: roof, width: wide, height: max(0, split - 1 - roof))
    }
    /// The track at a height, none on the line.
    private func row(at y: CGFloat) -> Int? { rows.indices.first { let r = rows[$0], t = top(r); return r.kind.isSound == (y > split) && y >= t && y < t + r.h } }

    private var topPic: Row { rows.first { $0.kind.isPic } ?? Row(kind: .pic(1), y: roof + 8, h: CGFloat(Lanes.pic)) }
    /// Where a track that isn't there yet would be.
    private func y(of lane: Int) -> CGFloat {
        if let r = rows.first(where: { $0.kind == .pic(lane) }) { return top(r) }
        return max(roof + 2, top(topPic) - CGFloat(lane - topPic.kind.lane) * (CGFloat(max(Lanes.least, fit0.pic)) + Self.between))
    }
    /// Its height: a new one only as much as there is room for, so it covers nothing.
    private func h(of lane: Int) -> CGFloat {
        rows.first { $0.kind == .pic(lane) }?.h ?? min(CGFloat(max(Lanes.least, fit0.pic)), max(14, top(topPic) - Self.between - y(of: lane)))
    }
    private func y(ofSound lane: Int) -> CGFloat {
        if let r = rows.first(where: { $0.kind == .sound(lane) }) { return top(r) }
        return rows.last.map { top($0) + $0.h + Self.between } ?? roof
    }
    private func h(ofSound lane: Int) -> CGFloat { rows.first { $0.kind == .sound(lane) }?.h ?? CGFloat(max(Lanes.least, fit0.sound)) }
    /// The picture track at a height: over the highest one it is a new one, under V1 it is V1.
    private func lane(at y: CGFloat) -> Int {
        if y < top(topPic) - 1 { return topPic.kind.lane + 1 }
        return rows.last { $0.kind.isPic && y >= top($0) - Self.between / 2 }?.kind.lane ?? topPic.kind.lane
    }
    private func soundLane(at y: CGFloat) -> Int {
        let some = rows.filter(\.kind.isSound)
        if let l = some.last, y > top(l) + l.h + 2 { return l.kind.lane + 1 }
        return some.last { y >= top($0) - Self.between / 2 }?.kind.lane ?? 1
    }
    /// Where a sound from a panel lands: over the pictures the first track that is free there.
    private func soundLane(at y: CGFloat, _ t: Double, _ long: Double) -> Int {
        y > split ? soundLane(at: y) : p.freeSoundLane(t...(t + max(0.1, long)))
    }

    /// How far each side can be scrolled: up to a free place over the highest track, down to one under the last sound.
    /// (With something in the hand there has to be room for a new track, otherwise only for what is there.)
    private var scrollable: (pics: CGFloat, sounds: CGFloat) {
        let carried = if case .move = drag { CGFloat(Lanes.over) } else { CGFloat(6) }
        return (min(0, (rows.first?.y ?? 0) - carried - roof), max(0, (rows.last.map { $0.y + $0.h } ?? 0) + max(CGFloat(Lanes.under), carried) - bounds.height))
    }
    private func clampScroll() {
        ox = min(max(-Self.pad, ox), max(-Self.pad, CGFloat(length * px) - wide + 160))
        let most = scrollable
        oy = min(0, max(most.pics, oy))
        oz = max(0, min(most.sounds, oz))
    }

    // MARK: Heights

    private func again() { stack(); clampScroll(); place() }
    /// All tracks of one side higher or lower. What is at `y` stays there.
    func grow(sound: Bool, by f: Double, about y: CGFloat? = nil) {
        let look = TrackLook.shared, k = sound ? "A" : "V"
        let own = s.heights.filter { $0.key.hasPrefix(k) }, now = sound ? fit0.sound : fit0.pic
        // (with others that are at the end already it may be more or less than what is drawn)
        let new = Lanes.grown(own.isEmpty ? now : (sound ? look.sound : look.pic) ?? now, own, by: f, low: sound ? Lanes.least : Lanes.lowest)
        let at = y.flatMap { y in row(at: y).map { (kind: rows[$0].kind, part: (y - top(rows[$0])) / rows[$0].h, y: y) } }
        s.heights.merge(new.own) { $1 }
        if sound { look.sound = new.common } else { look.pic = new.common }
        stack()
        if let at, let r = rows.first(where: { $0.kind == at.kind }) { let o = r.y + at.part * r.h - at.y; if sound { oz = o } else { oy = o } }
        clampScroll()
        place()
    }
    func grow(sound: Bool, to h: Double) { grow(sound: sound, by: h / max(1, sound ? fit0.sound : fit0.pic)) }
    /// One track. nil: as high as the others again.
    func set(_ track: String, high: Double?) {
        s.heights[track] = high.map { (Lanes.least...Lanes.most).clamp($0) }
        stack()
        // (its edge stays in sight, so it can be taken again)
        if high != nil, let n = rows.firstIndex(where: { $0.kind.key == track }) {
            let f = side(rows[n].kind.isSound), r = rows[n]
            if r.kind.isSound { oz = max(oz, r.y + r.h + 6 - f.maxY) } else { oy = min(oy, r.y - 6 - f.minY) }
        }
        clampScroll()
        place()
    }
    /// Everything as it was before anybody touched it.
    func even() {
        (TrackLook.shared.pic, TrackLook.shared.sound, s.heights, s.line, kept, oy, oz) = (nil, nil, [:], nil, nil, 0, 0)
        again()
    }
    /// The line between pictures and sounds. nil: where it is by itself.
    func put(line y: CGFloat?) {
        s.line = y.map { y in
            let room = bounds.height - roof, least = CGFloat(Lanes.leastSide)
            return Double(min(room - least, max(least, y - roof)) / max(1, room))
        }
        if y == nil { kept = nil }
        again()
    }
    /// The mouse can take the line there.
    func isLine(_ y: CGFloat) -> Bool { abs(y - split) <= 6 }

    var pxRange: ClosedRange<Double> {
        let lo = max(0.05, Double(wide - 60) / max(1, length))
        return min(lo, 200)...max(900, lo * 2)
    }
    func fit() { px = pxRange.clamp(Double(wide - 60) / max(1, length)); if length < 6 { px = min(px, 110) }; ox = -Self.pad; whole = true; s.zoom.set(px); place() }
    func zoom(to new: Double, about at: CGFloat?) {
        whole = false
        let a = at ?? { let h = x(s.stage.time); return h >= 0 && h <= wide ? h : wide / 2 }()
        let t = time(a)
        px = pxRange.clamp(new)
        ox = CGFloat(t * px) - a
        clampScroll()
        s.zoom.set(px)
        place()
    }

    override func layout() {
        super.layout()
        if drag == nil {
            if abs(bounds.height - tallness) > 0.5 { (kept, tallness) = (nil, bounds.height) }
            stack()
        }
        // (all of it was seen: in a window of another size it is again)
        if bounds.width > 200, !items.isEmpty, !fitted || whole && abs(bounds.width - laid) > 0.5 { fitted = true; fit() } else { clampScroll(); place() }
        laid = bounds.width
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); boxes.values.forEach { $0.forget() }; place() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); boxes.values.forEach { $0.forget() }; place() }

    private func tick(_ t: Double) {
        // while it plays the timeline turns the page
        if s.stage.playing, drag == nil {
            let h = x(t)
            if h > wide - 30 || h < 0 { ox = CGFloat(t * px) - 60; clampScroll(); place(); return }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        putPlayhead()
        CATransaction.commit()
    }
    private func putPlayhead() {
        let h = x(s.stage.time).rounded()
        playhead.frame = CGRect(x: h - 0.75, y: 4, width: 1.5, height: bounds.height - 4)
        playhead.isHidden = h < -8 || h > wide + 8
        voice.show(s.stage.time, window?.backingScaleFactor ?? 2, x: x, room: side(true), row: { l in rows.first { $0.kind == .sound(l) }.map { CGRect(x: 0, y: top($0), width: 0, height: $0.h) } }, end: rows.last.map { top($0) + $0.h } ?? 0)
        // (while it plays none of them is the one that would be changed)
        for b in keyed { b.light(s.stage.playing ? nil : x(s.stage.time) - b.frame.minX, near: CGFloat(0.025 * px)) }
    }
    /// The boxes that show keyframes.
    private var keyed: [Box] = []
    /// The keyframes of a selected thing, or of everything, in seconds of the video.
    private func marks(_ i: Item) -> [(id: UUID, at: Double)] {
        guard s.allKeys || s.picked.contains(i.id), i.owner == nil else { return [] }
        switch i.thing {
        case .stack(let b): return b.keyframes.filter { $0.t >= -0.001 && $0.t <= b.length + 0.001 }.map { ($0.id, i.start + $0.t) }
        case .clip(let c) where !c.keyframes.isEmpty:
            let rt = c.retime, some = c.keyframes.filter { $0.t >= c.inPoint - 0.001 && $0.t <= c.outPoint + 0.001 }
            return some.map { ($0.id, i.start + rt.local(atSource: $0.t)) }
        case .layer(let o): return o.keys.filter { $0.t >= -0.001 && $0.t <= o.duration + 0.001 }.map { ($0.id, o.start + $0.t) }
        default: return []
        }
    }

    private func place() {
        guard bounds.width > Self.head, window != nil || SelfDrive.on else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { draw() }
        CATransaction.commit()
    }

    private func draw() {
        let scale = window?.backingScaleFactor ?? 2
        layer!.backgroundColor = Ink.nsBack.cgColor
        board.frame = CGRect(x: Self.head, y: 0, width: wide, height: bounds.height)
        for l in [bands, top] { l.frame = board.bounds }
        // (what lies in them keeps the places of the whole timeline)
        for (l, sound) in [(upper, false), (lower, true)] { let f = side(sound); l.bounds = f; l.position = CGPoint(x: f.midX, y: f.midY) }
        for l in [films, frames, joins] { l.frame = board.bounds }
        heads.frame = CGRect(x: 0, y: 0, width: Self.head, height: bounds.height)
        let held = { if case .line = drag { true } else { near == .line } }()
        heads.show(rows, top: rows.map(top), split: split, roof: roof, held: held)
        strip.isHidden = p.parts == nil
        strip.frame = CGRect(x: 0, y: Self.ruler, width: bounds.width, height: PartsStrip.high)
        if !strip.isHidden { strip.show(ox: ox, px: px) }
        // the rows
        while bands.sublayers?.count ?? 0 < rows.count { let l = CALayer(); l.actions = Box.still; l.cornerRadius = 5; bands.addSublayer(l) }
        for (k, l) in (bands.sublayers ?? []).enumerated() {
            l.isHidden = k >= rows.count
            guard k < rows.count else { continue }
            let f = CGRect(x: -6, y: top(rows[k]), width: wide + 12, height: rows[k].h).intersection(side(rows[k].kind.isSound).insetBy(dx: -6, dy: 0))
            l.isHidden = f.isNull
            guard !f.isNull else { continue }
            l.frame = f
            l.backgroundColor = Ink.nsPanel.withAlphaComponent(rows[k].locked ? 0.25 : 0.6).cgColor
        }
        // what is on them
        var seen = Set<UUID>()
        (keyed, keySpots, inHand, places) = ([], [], [], [:])
        for (n, i) in items.enumerated() {
            let h = self.held[i.id]
            if h == nil || copying { box(i.id, i, i.start, i.end, nil, nil, CGFloat(n) / CGFloat(items.count + 1), false, scale, &seen) }
            if let h { box(copying ? .made(from: i.id.uuidString, "in the hand") : i.id, i, h.start, h.end, h.y, h.h, 2, true, scale, &seen) }
        }
        for (id, b) in boxes where !seen.contains(id) { b.removeFromSuperlayer(); boxes[id] = nil }
        drawStacks(scale)
        drawJoins(scale)
        drawSlip(scale)
        // the marked part
        marked.isHidden = s.range == nil
        if let r = s.range {
            marked.frame = CGRect(x: x(r.lowerBound), y: 0, width: CGFloat((r.upperBound - r.lowerBound) * px), height: bounds.height)
            marked.backgroundColor = Ink.nsPick.withAlphaComponent(0.13).cgColor
        }
        divide.frame = CGRect(x: 0, y: split - (held ? 1.5 : 0.5), width: wide, height: held ? 3 : 1)
        divide.backgroundColor = (held ? Ink.nsPick : Ink.nsDivide).cgColor
        let most = scrollable
        for (l, sound) in zip(bars, [false, true]) {
            let f = side(sound).insetBy(dx: 0, dy: 3), more = sound ? most.sounds : -most.pics, all = f.height + more
            l.isHidden = more < 1 || f.height < 24
            guard !l.isHidden else { continue }
            let long = max(14, f.height * f.height / all), at = (sound ? oz : oy - most.pics) / more
            l.frame = CGRect(x: wide - 6, y: f.minY + (f.height - long) * at, width: 3, height: long)
            l.backgroundColor = Ink.nsText.withAlphaComponent(0.28).cgColor
        }
        rulerLayer.frame = CGRect(x: 0, y: 0, width: wide, height: Self.ruler)
        rulerLayer.contentsScale = scale
        rulerLayer.show(ox: ox, px: px, back: Ink.nsPanel.cgColor, ink: Ink.nsFaint, line: Ink.nsLine.cgColor, frame: s.stage.frame, range: s.range, pick: Ink.nsPick.cgColor)
        tempo.show(p.tempo, ox: ox, px: px, size: board.bounds.size, from: Self.ruler, end: length)
        playhead.backgroundColor = Ink.nsPick.cgColor
        knob.path = CGPath(roundedRect: CGRect(x: -5.5, y: 0, width: 12.5, height: 14), cornerWidth: 4, cornerHeight: 4, transform: nil)
        knob.fillColor = Ink.nsPick.cgColor
        snapLine.backgroundColor = Ink.nsText.withAlphaComponent(0.55).cgColor
        cutLine.backgroundColor = Ink.nsPick.cgColor
        dropLine.backgroundColor = Ink.nsPick.cgColor
        fresh.backgroundColor = Ink.nsPick.withAlphaComponent(0.1).cgColor
        fresh.borderColor = Ink.nsPick.withAlphaComponent(0.55).cgColor
        lasso.borderColor = Ink.nsPick.cgColor
        lasso.backgroundColor = Ink.nsPick.withAlphaComponent(0.1).cgColor
        putPlayhead()
    }

    private func box(_ key: UUID, _ i: Item, _ a: Double, _ b: Double, _ y: CGFloat?, _ high: CGFloat?, _ z: CGFloat, _ lifted: Bool, _ scale: CGFloat, _ seen: inout Set<UUID>) {
        let x0 = x(a), x1 = x(b), r = rows[i.row]
        guard x1 > -40, x0 < wide + 40 else { return }
        let place = side(i.kind.isSound), high = high ?? r.h, low = Lanes.isLow(Double(high)), y0 = y ?? top(r)
        guard y0 < place.maxY, y0 + high > place.minY else { return }
        // (a box keeps its look only as long as it is the same thing)
        let look: Box.What
        switch slid?.ids.contains(i.id) == true ? i.thing.slipped(by: slid!.by) : i.thing {
        case .gap: look = .gap
        case .words(let t, let off): look = .words(t, off: off)
        // moved along it shows the same part, an edge that is pulled shows more or less of it
        case .clip(let c): look = .clip(c, name: Files.name(c.mediaFile), head: lifted && b - a != i.end - i.start ? a - i.start : 0)
        case .stack(let x): look = .stack(x, head: lifted && b - a != i.end - i.start ? a - i.start : 0)
        case .layer(let o): look = .layer(o, cut: lifted && b - a != i.end - i.start ? a - i.start : 0)
        case .sound(let o): let along = lifted && abs((b - a) - (i.end - i.start)) < 1e-9; look = .sound(o, head: along ? 0 : a - i.start, moved: along, duck: s.p.autoMix?.duck(for: o.id))
        }
        seen.insert(key)
        let box = boxes[key] ?? { let n = Box(); boxes[key] = n; (i.kind.isSound ? lower : films).addSublayer(n); return n }()
        let f = CGRect(x: x0 + 0.5, y: y0, width: max(2, x1 - x0 - 1), height: high)
        box.contentsScale = scale
        if lifted, box.zPosition != z { (i.kind.isSound ? lower : films).addSublayer(box) }   // over all the others
        box.zPosition = z
        box.bendEnds = i.clip?.hasCurve == true && s.picked.contains(i.id) ? covered(i.id) : Bend.Ends()
        box.bendOver = { if case .bend(let id, let n) = near, id == i.id { n } else { nil } }()
        // (what can't be read is marked: its place in the video is black)
        let file: String? = switch i.thing { case .clip(let c): c.mediaFile; case .layer(let o): o.kind.mediaFile; case .sound(let a): a.file; default: nil }
        let bad = file.flatMap { Grants.shared.bad[$0] } != nil
        let kind = sorts.of[i.id] ?? (i.kind.isPic ? .video : i.kind.isSound ? .sounds : .titles)
        let skin = Box.Skin(pictures: TrackLook.shared.pictures && !low, fill: Ink.kind(kind, gif: sorts.gifs.contains(i.id)), voice: voice(i), sunk: max(0, place.minY - y0))
        box.show(look, f, skin: skin, px: px, seen: -40...(wide + 40), picked: s.picked.contains(i.whole), over: hover == i.whole && !r.locked, bad: bad, scale: scale)
        if lifted { inHand.append(f) }
        if !lifted || !copying { places[i.id] = f }
        // moved along they go with it, an edge that is pulled leaves them where they are
        let along = lifted && abs((b - a) - (i.end - i.start)) < 1e-9, from = along ? i.start : a, own = Lanes.hasKeys(Double(high)) ? marks(i) : []
        let over: UUID? = { if case .key(_, let k) = near { k } else { nil } }()
        box.keys(own.map { ($0.id, CGFloat(($0.at - from) * px)) }, picked: s.pickedKeys, over: over, small: !s.picked.contains(i.id))
        if box.hasKeys {
            keyed.append(box)
            if !lifted, !r.locked { for k in own { if let at = box.spot(k.id) { keySpots.append(KeySpot(owner: i.id, id: k.id, at: k.at, place: CGPoint(x: f.minX + at.x, y: f.minY + at.y))) } } }
        }
        if r.locked { box.opacity *= 0.7 }
        if lifted, copying { box.opacity *= 0.85 }
    }

    /// Whether a clip sounds: one that doesn't has no wave under its pictures.
    private func voice(_ i: Item) -> Box.Voice {
        if let b = i.stack { return b.sounds ? .own(b.volume) : .none }
        guard let c = i.clip, !c.still, WaveformCache.shared.peaks(c.mediaFile)?.isEmpty != true else { return .none }
        if c.volume > 0.0005 { return .own(c.volume) }
        // (only its track is silent, or another one plays alone)
        if let v = p.tracks?.volumes[c.id.uuidString], v > 0.0005 { return .hushed(v) }
        return apart.contains(i.id) ? .none : .off
    }
    /// How high the pictures of a clip are, over its wave.
    private func film(_ i: Item) -> CGFloat { let h = rows[i.row].h; return h - (voice(i).sounds ? CGFloat(Lanes.wave(Double(h), pictures: TrackLook.shared.pictures)) : 0) }

    /// Where everything that is seen lies now.
    private var places: [UUID: CGRect] = [:]
    private func drawStacks(_ scale: CGFloat) {
        signs = []
        guard !p.stacks.isEmpty || !wraps.isEmpty else { return }
        var seen = Set<UUID>()
        let shut = p.locked
        for x in p.stacks {
            let open = s.openStacks.contains(x.id), own = Set(x.layerIDs)
            var floors: [CGRect] = []
            if open {
                let clips = x.clipIDs.compactMap { places[$0] }
                if let f = clips.first { floors.append(clips.reduce(f) { $0.union($1) }) }
            } else if let f = places[x.id] { floors.append(f) }
            for i in items where own.contains(i.id) { if let f = places[i.id] { floors.append(f) } }
            guard !floors.isEmpty else { continue }
            seen.insert(x.id)
            let w = wraps[x.id] ?? { let n = StackFrame(); wraps[x.id] = n; frames.addSublayer(n); return n }()
            // the sign lies on its lowest floor, at the right end of what is seen of it
            let base = floors[0], size = StackFrame.sign, right = min(base.maxX, wide)
            let room = right - max(0, base.minX) > size.width + 34 && base.height >= size.height + 4
            let at = room ? CGRect(x: right - size.width - 4, y: base.minY + 4, width: size.width, height: size.height) : nil
            if let at, !shut.contains(x.id) { signs.append((x.id, at)) }
            w.show(floors, sign: at, open: open, picked: s.picked.contains(x.id), over: near == .sign(x.id), scale: scale)
        }
        for (id, w) in wraps where !seen.contains(id) { w.removeFromSuperlayer(); wraps[id] = nil }
    }

    /// What transitions cover at both ends of a clip.
    private func covered(_ id: UUID) -> Bend.Ends {
        var e = Bend.Ends()
        for (j, span) in spans {
            if j.id == id { e.start = CGFloat((span.upperBound - j.start) * px) }
            if j.before.id == id { e.end = CGFloat((j.start - span.lowerBound) * px) }
        }
        return e
    }

    /// Things in the hand, as they are drawn.
    private var inHand: [CGRect] = []
    /// Under the names of the clips and over their sound.
    private static let under: CGFloat = 22

    /// Transitions lie across their cuts exactly as long as they are. A picked cut without one is a line and a button.
    private func drawJoins(_ scale: CGFloat) {
        (joinSpots, plusSpot) = ([], nil)
        // a cut in the hand takes its transition along, as it will lie there, others wait until their clips are let go
        func now(_ j: Project.Joint, _ span: ClosedRange<Double>) -> ClosedRange<Double>? {
            if case .roll(let a, let b, _) = drag { return held.isEmpty ? span : j.rolled(a.id, b.id, by: amount).span }
            return copying || held[inBlock[j.id] ?? j.id] == nil && held[inBlock[j.before.id] ?? j.before.id] == nil ? span : nil
        }
        var n = 0
        for (j, was) in spans {
            guard let r = rows.first(where: { $0.kind == .pic(j.lane) }), Lanes.hasJoins(Double(r.h)), x(was.upperBound) > -400, x(was.lowerBound) < wide + 400, let span = now(j, was) else { continue }
            let a0 = x(span.lowerBound), b0 = x(span.upperBound), w = max(4, b0 - a0)
            let f = CGRect(x: (a0 + b0 - w) / 2, y: top(r) + Self.under, width: w, height: CGFloat(Lanes.join(Double(r.h))))
            guard f.maxX > -20, f.minX < wide + 20, !inHand.contains(where: { if case .move = drag { $0.intersects(f) } else { false } }) else { continue }
            if !r.locked { joinSpots.append((j.id, f)) }
            if joinBands.count <= n { let l = JoinBand(); joins.addSublayer(l); joinBands.append(l) }
            let l = joinBands[n], over: Bool
            switch near { case .join(let id, _): over = id == j.id; case .roll(_, let id): over = id == j.id; default: over = false }
            l.isHidden = false
            l.opacity = r.locked ? 0.6 : 1
            l.show(j.cut?.name ?? "", f, picked: s.pickedCut == j.id, over: over && !r.locked, seen: 0...wide, scale: scale)
            n += 1
        }
        for k in n..<max(n, joinBands.count) { joinBands[k].isHidden = true }
        // the picked cut
        let idle = if case .button = drag { true } else { drag == nil }
        let one = s.pickedCut.flatMap { id in joints.first { $0.id == id } }.flatMap { $0.cut == nil && idle ? $0 : nil }
        cutLine.isHidden = true
        plus.isHidden = true
        guard let j = one, let r = rows.first(where: { $0.kind == .pic(j.lane) }) else { return }
        let at = x(j.start)
        cutLine.isHidden = false
        cutLine.frame = CGRect(x: at - 1.5, y: top(r) - 2, width: 3, height: r.h + 4)
        guard !r.locked, Lanes.hasJoins(Double(r.h)), at > -10, at < wide + 10 else { return }
        // (between short clips only as big as leaves something of them to click on)
        let small = CGFloat(min(j.before.duration, j.after.duration) * px) < JoinButton.width
        let w = small ? JoinButton.high : JoinButton.width, f = CGRect(x: min(max(4, at - w / 2), wide - w - 4), y: top(r) + Self.under, width: w, height: JoinButton.high)
        plus.isHidden = false
        plus.show(f, small: small, over: { if case .plus = near { true } else { false } }(), scale: scale)
        plusSpot = (j.id, f, small)
    }

    /// The mode in which the mouse moves what plays inside of clips: it has to be seen that it is on.
    private func drawSlip(_ scale: CGFloat) {
        slipLine.isHidden = !s.slipping
        slipPill.isHidden = !s.slipping
        ghost.isHidden = true
        guard s.slipping else { return }
        slipLine.frame = CGRect(x: 0, y: roof - 2, width: wide, height: 2)
        slipLine.backgroundColor = Ink.nsLime.cgColor
        slipPill.show(CGPoint(x: wide - 10, y: roof + 4), over: near == .slipOff, scale: scale)
        // how much footage there is on both sides of the clip in the hand
        guard case .slip(let m) = drag, let i = item(m.grab.id) else { return }
        let d = slid?.by ?? 0, r = rows[i.row], a = x(i.start - m.own.upperBound + d), b = x(i.end - m.own.lowerBound + d)
        ghost.isHidden = false
        ghost.frame = CGRect(x: a, y: top(r) - 3, width: max(2, b - a), height: r.h + 6).intersection(side(r.kind.isSound).insetBy(dx: -1e6, dy: 0))
        ghost.borderColor = Ink.nsPick.cgColor
        ghost.backgroundColor = Ink.nsPick.withAlphaComponent(0.12).cgColor
    }

    // MARK: Scrolling

    /// As in DaVinci: Option zooms, Shift changes the heights of the side the mouse is on, Cmd moves in time.
    override func scrollWheel(with e: NSEvent) {
        let q = convert(SelfDrive.wheelAt ?? e.locationInWindow, from: nil), at = q.x - Self.head, sound = q.y > split
        var dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        if !e.hasPreciseScrollingDeltas { dx *= 12; dy *= 12 }
        // (with Shift the system turns the wheel of a mouse sideways)
        let far = abs(dx) > abs(dy) ? dx : dy, keys = e.modifierFlags
        if keys.contains(.option) { zoom(to: px * pow(1.01, Double(far)), about: at); return }
        if keys.contains(.shift), !keys.contains(.command) {
            // (what a trackpad does by itself after the fingers are gone isn't wanted here)
            if e.momentumPhase == [], drag == nil, far != 0 { grow(sound: sound, by: pow(1.008, Double(far)), about: q.y) }
            return
        }
        if keys.contains(.command) { ox -= far } else if abs(dy) > abs(dx) {
            // a mouse has only one wheel: when there is nothing to see above or below, it moves in time
            let most = scrollable
            if sound ? most.sounds > 0 : most.pics < 0 { if sound { oz -= dy } else { oy -= dy } } else { ox -= dy }
        } else { ox -= dx }
        clampScroll()
        place()
    }
    override func magnify(with e: NSEvent) { zoom(to: px * (1 + Double(e.magnification)), about: convert(e.locationInWindow, from: nil).x - Self.head) }

    // MARK: Under the mouse

    /// The clip at an end of a block: itself, or the first or the last one of a closed Stack.
    private func clip(_ i: Item, leading: Bool) -> UUID { i.stack.flatMap { leading ? $0.parts.first : $0.parts.last }?.clip.id ?? i.id }
    private func clip(_ id: UUID?, leading: Bool) -> UUID? { id.map { id in item(id).map { clip($0, leading: leading) } ?? id } }

    enum Spot: Equatable {
        case nothing, ruler, line, locked(String)
        case item(UUID)
        case edge(UUID, leading: Bool)
        case roll(UUID, UUID)
        case fade(UUID, leading: Bool)
        case mark(start: Bool)
        /// An edge of a transition, the button on a cut without one (`all`: its arrow), a keyframe, a point of a speed
        /// curve, what plays inside a clip, the sign that says Slip is on.
        case join(UUID, leading: Bool), plus(UUID, all: Bool), key(UUID, UUID), bend(UUID, Int), slip(UUID), slipOff
        /// The sign of a Stack: opens or closes it.
        case sign(UUID)
        /// It looks different under the mouse.
        var glows: Bool { switch self { case .join, .plus, .key, .bend, .slipOff, .roll, .line, .sign: true; default: false } }
    }
    private var hover: UUID?
    private var near: Spot = .nothing

    func item(_ id: UUID) -> Item? { items.first { $0.id == id } ?? inBlock[id].flatMap { x in items.first { $0.id == x } } ?? layered(id) }
    /// A closed Stack of layers alone, as one thing from its first layer to its last.
    private func layered(_ id: UUID) -> Item? {
        guard let x = p.stack(named: id), x.isLayersOnly, let t = p.stackTime(x), let i = items.first(where: { $0.owner == id }) else { return nil }
        return Item(id: id, row: i.row, start: t.start, end: t.end, kind: i.kind, thing: .stack(StackBlock(layers: x, p)))
    }

    /// `button`: also the one on a picked cut.
    func spot(_ at: CGPoint, button: Bool = true) -> Spot {
        let q = CGPoint(x: at.x - Self.head, y: at.y)
        if q.y < Self.ruler {
            if let r = s.range { if abs(q.x - x(r.lowerBound)) < 6 { return .mark(start: true) }; if abs(q.x - x(r.upperBound)) < 6 { return .mark(start: false) } }
            return .ruler
        }
        if q.y < roof { return .nothing }   // (the strip of parts lies over the tracks)
        if s.slipping, slipPill.frame.contains(q) { return .slipOff }
        if isLine(q.y) { return .line }
        guard let r = row(at: q.y) else { return .nothing }
        let all = items.filter { $0.row == r }, here = all.filter { !$0.isGap }
        if rows[r].locked { return here.contains { q.x >= x($0.start) && q.x <= x($0.end) } ? .locked(rows[r].name) : .nothing }
        if let x = signs.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(q) }) { return .sign(x.id) }
        if button, let b = plusSpot, b.frame.contains(q) { return .plus(b.id, all: !b.small && q.x > b.frame.maxX - JoinButton.arrowWidth) }
        if let k = keySpots.filter({ abs($0.place.y - q.y) < 9 && abs($0.place.x - q.x) < 8 }).min(by: { abs($0.place.x - q.x) < abs($1.place.x - q.x) }) { return .key(k.owner, k.id) }
        for j in joinSpots where j.frame.insetBy(dx: -6, dy: -1).contains(q) {
            // (seen from far away the clips are what is clicked on, not what lies on their edges)
            guard let k = here.firstIndex(where: { $0.id == inBlock[j.id] ?? j.id }), k > 0 else { continue }
            let f = j.frame, room = CGFloat(min(here[k - 1].end - here[k - 1].start, here[k].end - here[k].start) * px), inside = min(6, f.width / 4)
            guard room > 24, f.insetBy(dx: -min(6, room / 6), dy: -1).contains(q) else { continue }
            if q.x < f.minX + inside { return .join(j.id, leading: true) }
            if q.x > f.maxX - inside { return .join(j.id, leading: false) }
            return .roll(clip(here[k - 1], leading: false), j.id)
        }
        let e = Self.edge
        // a cut: the end of one, the middle, the start of the other
        if rows[r].kind.isPic {
            for (a, b) in zip(here, here.dropFirst()) where a.owner == nil && b.owner == nil && b.start <= a.end + Project.gapMin && abs(q.x - x(b.start)) < e + 2 {
                let d = q.x - x(b.start), room = min(CGFloat((a.end - a.start) * px), CGFloat((b.end - b.start) * px))
                if room < 24 { break }
                return abs(d) <= 3 ? .roll(clip(a, leading: false), clip(b, leading: true)) : d < 0 ? .edge(a.id, leading: false) : .edge(b.id, leading: true)
            }
        }
        guard let i = here.last(where: { q.x >= x($0.start) - 3 && q.x <= x($0.end) + 3 }) else {
            return all.last { $0.isGap && q.x >= x($0.start) && q.x <= x($0.end) }.map { .item($0.id) } ?? .nothing
        }
        if let own = i.owner {
            // the ends of a Stack that has only layers, otherwise its clips have them
            if inBlock.values.contains(own) { return .item(own) }
            let mine = items.filter { $0.owner == own }, near = min(e, (x(i.end) - x(i.start)) / 4)
            if q.x < x(i.start) + near, !mine.contains(where: { $0.start < i.start - 0.001 }) { return .edge(own, leading: true) }
            if q.x > x(i.end) - near, !mine.contains(where: { $0.end > i.end + 0.001 }) { return .edge(own, leading: false) }
            return .item(own)
        }
        let w = x(i.end) - x(i.start), reach = min(e, w / 4)
        if case .sound(let a) = i.thing, q.y < top(rows[r]) + 12, w > 40, !Lanes.isLow(Double(rows[r].h)) {
            if abs(q.x - (x(i.start) + CGFloat(a.fades.in * px) + 6)) < 8 { return .fade(i.id, leading: true) }
            if abs(q.x - (x(i.end) - CGFloat(a.fades.out * px) - 6)) < 8 { return .fade(i.id, leading: false) }
        }
        if q.x < x(i.start) + reach { return .edge(i.id, leading: true) }
        if q.x > x(i.end) - reach { return .edge(i.id, leading: false) }
        if s.slipping, i.clip != nil || i.kind.isSound { return .slip(i.id) }
        // (points of a curve only on what is selected, so nothing is in the way of moving clips)
        if let c = i.clip, Bend.takes(c, w - 1), s.picked.contains(i.id), Lanes.hasCurve(film: Double(film(i))) {
            let size = CGSize(width: w - 1, height: film(i)), o = CGPoint(x: q.x - x(i.start), y: q.y - top(rows[r]))
            let all = Bend.dots(c, c.retime, head: 0, px: px, size, ends: covered(i.id)).enumerated().map { (n: $0, far: hypot($1.x - o.x, $1.y - o.y)) }
            if let d = all.min(by: { $0.far < $1.far }), d.far < 8 { return .bend(i.id, d.n) }
        }
        return .item(i.id)
    }

    /// Where a walk finds them.
    func place(of what: String, _ n: [Int], _ part: String) -> CGPoint? {
        let k = (n.first ?? 1) - 1
        switch what {
        case "join":
            guard joinSpots.indices.contains(k) else { return nil }
            let f = joinSpots[k].frame
            return CGPoint(x: part == "start" ? f.minX : part == "end" ? f.maxX : f.midX, y: f.midY)
        case "diamond": return keySpots.indices.contains(k) ? keySpots[k].place : nil
        case "plus": return plusSpot.map { CGPoint(x: part == "all" ? $0.frame.maxX - 8 : $0.frame.minX + min(20, $0.frame.width / 2), y: $0.frame.midY) }
        case "slipoff": return s.slipping ? CGPoint(x: slipPill.frame.midX, y: slipPill.frame.midY) : nil
        case "bend":
            let some = items.filter { $0.kind == .pic(1) && !$0.isGap }.sorted { $0.start < $1.start }
            guard some.indices.contains(k), let c = some[k].clip, n.count > 1 else { return nil }
            let r = rows[some[k].row], all = Bend.dots(c, c.retime, head: 0, px: px, CGSize(width: x(some[k].end) - x(some[k].start) - 1, height: film(some[k])), ends: covered(some[k].id))
            return all.indices.contains(n[1] - 1) ? CGPoint(x: x(some[k].start) + all[n[1] - 1].x, y: top(r) + all[n[1] - 1].y) : nil
        default: return nil
        }
    }

    /// The curve of a selected clip with one more point where the mouse is. `near`: only right on the line.
    private func bending(_ id: UUID, _ at: CGPoint, near: Bool) -> [SpeedPoint]? {
        guard s.picked.contains(id), let i = item(id), let c = i.clip, let p = c.speedCurve, Bend.takes(c, x(i.end) - x(i.start) - 1) else { return nil }
        let r = rows[i.row], high = film(i), y = at.y - top(r), rt = c.retime, local = time(at.x - Self.head) - i.start
        guard Lanes.hasCurve(film: Double(high)), y < high, !near || abs(CGFloat(Bend.y(Bend.speed(c, rt, at: local))) * high - y) < 7 else { return nil }
        return CurveGraph.adding(Bend.place(c, rt, at: local), to: p)?.points
    }
    private func bend(_ id: UUID, _ q: [SpeedPoint]) {
        let closing = s.closeGaps
        s.peek { $0.retime([id], close: closing) { $0.speedCurve = q } }
        s.keepPreview(L("Speed curve", "Rychlostní křivka"), settled: true)
    }

    /// The cut the mouse is on or close to on its track.
    private func cut(near at: CGPoint) -> Project.Joint? {
        let q = CGPoint(x: at.x - Self.head, y: at.y)
        guard let r = row(at: q.y).map({ rows[$0] }), r.kind.isPic, !r.locked else { return nil }
        func far(_ j: Project.Joint) -> CGFloat {
            guard let span = j.span else { return abs(x(j.start) - q.x) }
            return max(0, x(span.lowerBound) - q.x, q.x - x(span.upperBound))
        }
        // (of a short clip some of it stays only its own)
        let own = items.first { $0.kind == r.kind && !$0.isGap && q.x >= x($0.start) && q.x <= x($0.end) }.map { CGFloat(($0.end - $0.start) * px) / 4 } ?? 20
        return joints.filter { $0.lane == r.kind.lane && far($0) <= max(4, min(20, own)) }.min { far($0) < far($1) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func cursorUpdate(with e: NSEvent) { point(e) }
    override func mouseMoved(with e: NSEvent) { point(e) }
    override func mouseExited(with e: NSEvent) { NSCursor.arrow.set(); setNear(.nothing); setHover(nil); heads.point(nil) }
    private func setNear(_ sp: Spot) {
        guard near != sp else { return }
        let again = near.glows || sp.glows
        near = sp
        if again { place() }
    }
    private func setHover(_ id: UUID?) { if hover != id { hover = id; place() } }
    private func point(_ e: NSEvent) {
        guard drag == nil else { return }
        let at = convert(e.locationInWindow, from: nil), sp = spot(at)
        if at.x < Self.head, at.y >= roof {
            heads.point(at)
            setNear(sp == .line ? .line : .nothing)
            return setHover(nil)
        }
        heads.point(nil)
        if at.y < Self.ruler || at.y >= roof { cursor(sp).set() }   // (the strip has its own)
        setNear(sp)
        switch sp {
        case .item(let id), .edge(let id, _), .fade(let id, _), .key(let id, _), .bend(let id, _), .slip(let id), .sign(let id): setHover(id)
        default: setHover(nil)
        }
    }
    func cursor(_ sp: Spot) -> NSCursor {
        switch sp {
        case .edge(_, let l): l ? .resizeRight : .resizeLeft
        case .roll, .mark, .join: .resizeLeftRight
        case .line: .resizeUpDown
        case .fade, .plus, .key, .slipOff, .sign: .pointingHand
        case .bend: .openHand
        case .slip(let id): p.canSlip([id]) ? SlipPill.cursor : .operationNotAllowed
        case .locked: .operationNotAllowed
        default: .arrow
        }
    }

    // MARK: Snapping

    /// Where things catch: cuts, edges of everything, the playhead, the marks, the start.
    private func catches(but: Set<UUID>) -> [TimelineSnap.Target] {
        var c = [TimelineSnap.Target(t: 0, clip: false)]
        for i in items where !but.contains(i.id) && !but.contains(i.whole) && !i.isGap {
            let film = i.clip != nil || i.stack != nil
            c.append(.init(t: i.start, clip: film))
            c.append(.init(t: i.end, clip: film))
        }
        let now = s.stage.time
        c.append(.init(t: TimelineSnap.playhead(now, clipEdges: edges, fps: 1 / s.stage.frame), clip: false, at: now))
        if let r = s.range { c += [r.lowerBound, r.upperBound].map { .init(t: $0, clip: false) } }
        return c + p.beatLines(but: but).map { .init(t: $0, clip: false) }
    }
    /// Where clips begin and end, on any track.
    private var edges: [Double] { items.filter { $0.clip != nil || $0.stack != nil }.flatMap { [$0.start, $0.end] } }
    /// `ends`: the times that can catch. Gives back how much to add so the nearest one sits exactly (see `Catching`).
    private func snap(_ ends: [Double], _ to: [TimelineSnap.Target]) -> (Double, Double)? {
        guard s.snapping, !flags.contains(.command) else { return nil }
        return Catching.nearest(ends, to, px: px)
    }
    private func showSnap(_ t: Double?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        snapLine.isHidden = t == nil
        if let t { snapLine.frame = CGRect(x: x(t) - 0.5, y: Self.ruler, width: 1, height: bounds.height) }
        CATransaction.commit()
    }

    // MARK: Dragging

    private enum Drag {
        case scrub
        case mark(start: Bool)
        case press(UUID, CGPoint, add: Bool)      // the mouse is down, it may become a move
        case move(Moving)
        case edge(Item, leading: Bool, from: CGFloat)
        case roll(Item, Item, from: CGFloat)
        case fade(UUID, leading: Bool)
        case lasso(CGPoint, Set<UUID>)
        case join(JoinPull, leading: Bool, from: CGFloat)
        case keys(Set<UUID>, KeySpot, from: CGFloat, room: ClosedRange<Double>, clip: (before: Bool, after: Bool), add: Bool)
        case button(UUID, all: Bool, from: CGPoint)   // pressed, it does something when it is let go
        case bend(BendPull)
        case slip(Sliding)
        case line(was: Double?, from: CGFloat, at: CGFloat)
    }
    /// What plays inside of these is being moved. `room`: how far all of them can go, `own`: the one the mouse holds.
    private struct Sliding { var ids: Set<UUID>, grab: Item, from: CGFloat, room: ClosedRange<Double>, own: ClosedRange<Double> }
    private var slid: (ids: Set<UUID>, by: Double)?
    /// The mouse has really moved since it went down.
    private var begun = false
    /// Things in the hand: `grab` is the one the mouse holds, its track decides where the others go.
    private struct Moving {
        var items: [Item], grab: Item, from: CGPoint
        var ids: Set<UUID>, start: Double, end: Double
        /// Only pictures: with gaps closed they go between the others.
        var pics: Bool
    }
    /// Where they land when they are let go.
    private struct Landing { var by = 0.0, up = 0, down = 0, lane = 1, between: (after: UUID?, before: UUID?)? }
    private var drag: Drag?
    private var last = CGPoint.zero
    private var flags: NSEvent.ModifierFlags = []
    private var catching: [TimelineSnap.Target] = []
    private var landing = Landing()

    override func mouseDown(with e: NSEvent) {
        (window as? MainWindow)?.endTyping()
        window?.makeFirstResponder(self)
        let at = convert(e.locationInWindow, from: nil)
        last = at
        flags = e.modifierFlags
        s.unpickShelf()
        take(spot(at), at, clicks: e.clickCount)
    }
    private func take(_ sp: Spot, _ at: CGPoint, clicks: Int) {
        let add = flags.contains(.shift) || flags.contains(.command)
        begun = false
        setNear(sp)
        // (a clip that is clicked on is what is meant from now on, not the keyframes picked before)
        switch sp {
        case .item, .edge, .roll, .fade, .join, .bend, .slip: s.pickedKeys = []
        default: break
        }
        switch sp {
        case .ruler:
            s.stage.pause()
            drag = .scrub
            scrub(at)
        case .mark(let start): drag = .mark(start: start)
        case .line:
            if clicks == 2 { return put(line: nil) }
            drag = .line(was: s.line, from: at.y, at: split)
            place()
        case .nothing, .locked:
            if case .locked(let n) = sp { say(L("\(n) is locked", "Stopa \(n) je zamčená"), at) }
            if !add { s.picked = [] }
            s.stage.pause()
            s.stage.seek(max(0, time(at.x - Self.head)))
            drag = .lasso(at, add ? s.picked : [])
        case .item(let id):
            if clicks == 2, let q = bending(id, at, near: true) { return bend(id, q) }
            if clicks == 2, p.stack(named: id) != nil { return s.open(stack: id, at: time(at.x - Self.head)) }
            if clicks == 2, item(id)?.isGap != true { s.openItem(id); return }
            if add { if s.picked.contains(id) { s.picked.remove(id) } else { s.picked.insert(id) } } else if !s.picked.contains(id) { s.picked = [id] }
            drag = .press(id, at, add: add)
        case .edge(let id, let l):
            guard let i = item(id) else { return }
            if !s.picked.contains(id) { s.picked = [id] }
            s.stage.pause()
            if clicks == 2 { return write(i, leading: l) }
            catching = catches(but: [id])
            drag = .edge(i, leading: l, from: at.x)
            peek(i, leading: l, by: 0)
        case .roll(let a, let b):
            guard let i = item(a), let j = item(b) else { return }
            s.pickCut(before: b)
            s.stage.pause()
            catching = catches(but: [a, b])
            drag = .roll(i, j, from: at.x)
            peek(i, j, by: 0)
        case .fade(let id, let l): s.picked = [id]; drag = .fade(id, leading: l)
        case .slipOff: s.slipping = false
        case .sign(let id):
            guard clicks < 2 else { return }
            if s.openStacks.contains(id) { s.close(stack: id) } else { s.open(stack: id) }
        case .plus(let id, let all):
            // (the first press of a double click only picked the cut and the button came under the mouse)
            if clicks < 2 { drag = .button(id, all: all, from: at) }
        case .join(let id, let l):
            guard let j = joints.first(where: { $0.id == id }), let pull = JoinPull(j) else { return }
            s.pickCut(before: id)
            s.stage.pause()
            amount = pull.now
            drag = .join(pull, leading: l, from: at.x + ox)
            say(long(pull.seen(pull.now)), at)
        case .key(let owner, let key):
            let had = s.pickedKeys
            if !s.picked.contains(owner) { s.picked = add ? s.picked.union([owner]) : [owner] }
            if add { s.pickedKeys = had.symmetricDifference([key]) } else if !had.contains(key) || s.pickedKeys.isEmpty { s.pickedKeys = [key] }
            guard s.pickedKeys.contains(key), let k = keySpots.first(where: { $0.id == key }) else { return }
            s.stage.pause()
            let ids = s.pickedKeys, walls = p.keyWalls(ids)
            catching = catches(but: []) + keySpots.filter { !ids.contains($0.id) }.map { .init(t: $0.at, clip: false) }
            amount = 0
            drag = .keys(ids, k, from: at.x + ox, room: walls.room, clip: walls.clip, add: add)
            say(stamp(k.at), at)
        case .bend(let id, let n):
            guard let i = item(id), let c = i.clip, let q = c.speedCurve, q.indices.contains(n) else { return }
            s.stage.pause()
            if clicks == 2, n > 0, n < q.count - 1 { var less = q; less.remove(at: n); setNear(.nothing); return bend(id, less) }
            let along = max(0.01, q[n].v) / (px * max(0.001, c.outPoint - c.inPoint))
            drag = .bend(BendPull(id: id, n: n, points: q, from: at, high: Double(film(i)), along: along))
            say(Bend.name(q[n].v), at)
        case .slip(let id):
            if clicks == 2 { s.openItem(id); return }
            if add { if s.picked.contains(id) { s.picked.remove(id) } else { s.picked.insert(id) } } else if !s.picked.contains(id) { s.picked = [id] }
            guard let i = item(id), s.picked.contains(id) else { return }
            s.stage.pause()
            let ids = s.picked.subtracting(p.locked).filter { p.canSlip([$0]) }
            drag = .slip(Sliding(ids: ids, grab: i, from: at.x + ox, room: ids.contains(id) ? p.slipRoom(ids) : 0...0, own: p.slipRoom([id])))
        }
    }
    /// A menu under a button. (A walk has nobody to choose from it: it is only listed.)
    private func pop(_ m: NSMenu, _ at: CGPoint) {
        if SelfDrive.on { return SelfDrive.log("  menu: " + m.items.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: " | ")) }
        m.popUp(positioning: nil, at: at, in: self)
    }
    private func stamp(_ t: Double) -> String {
        let t = t + 0.0005, n = Int((t - t.rounded(.down)) / s.stage.frame)
        return t.clock + String(format: ":%02d", n)
    }
    private func long(_ d: Double) -> String {
        let n = Int((d / s.stage.frame).rounded())
        return Tongue.count(n, ("frame", "frames"), ("snímek", "snímky", "snímků")) + ", " + d.secs
    }

    override func mouseDragged(with e: NSEvent) {
        let at = convert(e.locationInWindow, from: nil)
        last = at
        flags = e.modifierFlags
        SelfDrive.timed("hand") { go(at) }
        pull()
    }
    override func flagsChanged(with e: NSEvent) {
        flags = e.modifierFlags
        if case .move = drag { go(last) } else { super.flagsChanged(with: e) }
    }

    private func go(_ at: CGPoint) {
        switch drag {
        case .scrub: scrub(at)
        case .mark(let start):
            let t = s.stage.grid(max(0, time(at.x - Self.head))), r = s.range ?? 0...0
            let a = start ? min(t, r.upperBound - 0.1) : r.lowerBound, b = start ? r.upperBound : max(t, r.lowerBound + 0.1)
            s.range = max(0, a)...b
        case .press(let id, let from, _):
            guard hypot(at.x - from.x, at.y - from.y) > 4, let one = item(id), !one.isGap else { return }
            // (of a Stack what the mouse really holds: its track is counted from there)
            let under = row(at: from.y), tx = time(from.x - Self.head)
            let grab = p.stack(named: id) == nil ? one : items.first { $0.whole == id && $0.row == under && tx >= $0.start - 0.001 && tx <= $0.end + 0.001 } ?? one
            if p.stack(named: id) != nil, p.locked.contains(id) { return s.sayLocked() }
            if !s.picked.contains(id) { s.picked.insert(id) }
            // everything selected goes along, an empty place and a locked track don't
            // (a whole Stack with something on a locked track stays)
            let shut = p.locked
            let some = items.filter { i in s.picked.contains(i.whole) && !i.isGap && (i.owner != nil || i.stack != nil ? !shut.contains(i.whole) : !rows[i.row].locked) }
            guard !some.isEmpty else { return }
            s.stage.pause()
            let ids = Set(some.map(\.id))
            // their own places hold them too, so a clip goes straight up without slipping aside
            catching = catches(but: ids)
            drag = .move(Moving(items: some, grab: grab, from: CGPoint(x: from.x + ox, y: from.y), ids: ids, start: some.map(\.start).min()!, end: some.map(\.end).max()!, pics: some.allSatisfy(\.kind.isPic)))
            NSCursor.closedHand.set()
            go(at)
        case .move(let m): move(m, at)
        case .line(_, let from, let was): if begun || abs(at.y - from) > 1 { begun = true; put(line: was + at.y - from) }
        case .edge(let i, let l, let from): trim(i, l, Double(at.x - from) / px)
        case .roll(let a, let b, let from):
            var d = Double(at.x - from) / px
            if let c = snap([b.start + d], catching) { d += c.0; showSnap(c.1) } else { showSnap(nil) }
            let want = s.stage.grid(b.start + d) - b.start, room = p.cutRange(clip(a, leading: false), clip(b, leading: true))
            d = room.clamp(want)
            held = [a.id: Held(start: a.start, end: a.end + d), b.id: Held(start: b.start + d, end: b.end)]
            amount = d
            place()
            peek(a, b, by: d)
            say(abs(want - d) > 0.001 ? stopped(a, b, later: want > d) : frames(d), at)
        case .fade(let id, let l):
            guard let i = item(id) else { return }
            let t = time(at.x - Self.head), v = min(Fade.most, max(0, l ? t - i.start : i.end - t))
            s.preview(settled: true) { q in if let k = q.audio.firstIndex(where: { $0.id == id }) { if l { q.audio[k].fadeIn = v > 0.05 ? v : nil } else { q.audio[k].fadeOut = v > 0.05 ? v : nil } } }
            say((l ? L("Fades in ", "Náběh ") : L("Fades out ", "Doběh ")) + v.secs, at)
        case .lasso(let from, let had):
            let r = CGRect(x: min(from.x, at.x), y: min(from.y, at.y), width: abs(at.x - from.x), height: abs(at.y - from.y))
            guard r.width > 4 || r.height > 4 else { return }
            bubble.isHidden = true
            lasso.isHidden = false
            lasso.frame = r.offsetBy(dx: -Self.head, dy: 0)
            s.picked = had.union(items.filter { i in
                !i.isGap && !rows[i.row].locked && CGRect(x: x(i.start) + Self.head, y: top(rows[i.row]), width: CGFloat((i.end - i.start) * px), height: rows[i.row].h).intersection(side(i.kind.isSound).insetBy(dx: -1e6, dy: 0)).intersects(r)
            }.map(\.whole))
        case .join(let pull, let l, let from): lengthen(pull, l, Double(at.x + ox - from) / px, at)
        case .keys(let ids, let k, let from, let room, let clip, _): slide(ids, k, Double(at.x + ox - from) / px, room, clip, at)
        case .button(_, _, let from):
            // the button isn't in the way: what is under it goes with the mouse
            guard hypot(at.x - from.x, at.y - from.y) > 4 else { return }
            drag = nil
            take(spot(from, button: false), from, clicks: 1)
            go(at)
        case .bend(var b):
            guard begun || hypot(at.x - b.from.x, at.y - b.from.y) > 2 else { return }
            begun = true
            NSCursor.closedHand.set()
            let q = b.points(at: at, fine: flags.contains(.shift)), id = b.id, closing = s.closeGaps
            drag = .bend(b)
            s.peek { $0.retime([id], close: closing) { $0.speedCurve = q } }
            let now = s.p.clipAnywhere(id)?.duration ?? 0
            say(Bend.name(q[b.n].v) + ", " + L("clip ", "klip ") + now.secs, at)
        case .slip(let m): slide(m, Double(at.x + ox - m.from) / px, at)
        case nil: break
        }
    }

    /// An edge of a transition in the hand. The picture shows the middle of its half, so it is seen how it changes.
    private func lengthen(_ pull: JoinPull, _ l: Bool, _ d: Double, _ at: CGPoint) {
        guard begun || abs(d * px) > 2 else { return }
        if !begun, let sp = pull.joint.span {
            let half = (l ? pull.joint.start - sp.lowerBound : sp.upperBound - pull.joint.start) * 0.4
            s.stage.seek(s.stage.grid(pull.joint.start + (l ? -half : half)))
        }
        begun = true
        let (n, stop) = pull.pulled(leading: l, l ? -d : d, frame: s.stage.frame), id = pull.joint.id
        if abs(n - amount) > 1e-6 {
            amount = n
            var c = pull.cut
            c.duration = n
            let new = c
            s.peek { try $0.setCut(id, new) }
        }
        say(stop.map { pull.why($0, leading: l) } ?? long(pull.seen(n)), at)
    }

    /// Keyframes in the hand: the one the mouse holds catches, the others go by the same.
    private func slide(_ ids: Set<UUID>, _ k: KeySpot, _ by: Double, _ room: ClosedRange<Double>, _ clip: (before: Bool, after: Bool), _ at: CGPoint) {
        guard begun || abs(by * px) > 2 else { return }
        begun = true
        var d = by
        if let c = snap([k.at + d], catching) { d += c.0; showSnap(c.1) } else { showSnap(nil); d = s.stage.grid(k.at + d) - k.at }
        let now = room.clamp(d)
        if abs(now - d) > 1e-6 { showSnap(nil) }
        if abs(now - amount) > 1e-6 {
            amount = now
            s.preview(still: true) { $0.moveKeys(ids, by: now) }
        }
        // (less than a frame of the way isn't worth words)
        guard abs(d - now) > s.stage.frame * 0.6 else { return say(stamp(k.at + now) + (abs(now) > 0.0005 ? "  " + frames(now) : ""), at) }
        let why = d > now ? (clip.after ? L("the clip ends here", "tady klip končí") : L("another keyframe is next", "vedle je další keyframe"))
            : clip.before ? L("the clip starts here", "tady klip začíná") : L("another keyframe is next", "vedle je další keyframe")
        say(stamp(k.at + now) + ", " + why, at)
    }

    /// Why a cut in the hand doesn't go any further.
    private func stopped(_ a: Item, _ b: Item, later: Bool) -> String {
        // the one that gets longer has no more footage, or the other one can't be shorter
        let grows = later ? a : b, other = later ? b : a, d = abs(amount), long = grows.end - grows.start
        if let c = grows.clip, c.trimLengthRange(leading: !later).upperBound < long + d + 0.01 {
            let n = Files.name(c.mediaFile)
            return later ? L("\(n) has nothing more after the cut", "\(n) už za střihem nic nemá") : L("\(n) has nothing more before the cut", "\(n) už před střihem nic nemá")
        }
        guard let c = other.clip else { return L("It can't be shorter", "Kratší už být nemůže") }
        return L("\(Files.name(c.mediaFile)) can't be shorter", "\(Files.name(c.mediaFile)) už kratší být nemůže")
    }

    /// Another part of the footage under the clips in the hand, they stay. The player shows how the clip will start and end.
    private func slide(_ m: Sliding, _ by: Double, _ at: CGPoint) {
        guard begun || abs(by * px) > 2 else { return }
        begun = true
        guard m.ids.contains(m.grab.id) else { return say(L("All of it plays already, there is nothing to move", "Hraje celý, není co posouvat"), at) }
        let fr = s.stage.frame, want = (by / fr).rounded() * fr, d = m.room.clamp(want)
        slid = (m.ids, d)
        amount = d
        place()
        var from: Double?
        switch m.grab.thing {
        case .clip(let was):
            let c = was.slipped(by: d), name = Files.name(c.mediaFile), last = max(c.inPoint, c.outPoint - fr * c.speed)
            from = c.inPoint
            s.show(Peek(left: .init(clip: c, at: c.inPoint, name: name, moves: true), right: .init(clip: c, at: last, name: name, moves: true), whole: true))
        case .sound(let a): from = a.slipped(by: d).inPoint
        default: break
        }
        let text = frames(d) + (from.map { L(", plays from ", ", hraje od ") + stamp($0) } ?? "")
        guard abs(want - d) > fr / 2 else { return say(text, at) }
        // (of several clips it can be another one that has nothing more)
        func ends(_ r: ClosedRange<Double>) -> Bool { want > d ? r.upperBound < d + 0.01 : r.lowerBound > d - 0.01 }
        let who = ends(m.own) ? nil : m.ids.first { ends(p.slipRoom([$0])) }
        let name = who.flatMap { id in p.clipAnywhere(id).map { Files.name($0.mediaFile) } ?? p.audio.first { $0.id == id }.map(\.name) }
        say(name.map { L("\($0) has no more footage", "\($0) už dál nic nemá") } ?? L("No more footage here", "Dál už záběr nemá"), at)
    }

    /// Near the edge of the window the timeline goes on by itself, along and to the tracks that aren't in sight.
    private var puller: Timer?
    private var pulling: CGPoint {
        let x = last.x - Self.head
        var v = CGPoint(x: x > wide - 20 ? min(18, (x - wide + 20) / 4) : x < 12 && ox > -Self.pad ? max(-18, (x - 12) / 4) : 0, y: 0)
        if case .move(let m) = drag {
            let most = scrollable, sound = m.grab.kind.isSound, f = side(sound)
            if last.y < f.minY + 14, sound ? oz > 0 : oy > most.pics { v.y = -5 } else if last.y > f.maxY - 14, sound ? oz < most.sounds : oy < 0 { v.y = 5 }
        }
        return v
    }
    private func pull() {
        if case .lasso = drag { return }
        guard pulling != .zero, drag != nil else { puller?.invalidate(); puller = nil; return }
        guard puller == nil else { return }
        puller = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.drag != nil else { return }
                let v = self.pulling
                self.ox = max(-Self.pad, self.ox + v.x)
                let most = self.scrollable
                if case .move(let m) = self.drag, m.grab.kind.isSound { self.oz = max(0, min(most.sounds, self.oz + v.y)) } else { self.oy = min(0, max(most.pics, self.oy + v.y)) }
                self.place()
                self.go(self.last)
                self.pull()
            }
        }
    }

    private func scrub(_ at: CGPoint) {
        var t = max(0, time(at.x - Self.head))
        if let c = snap([t], items.filter { $0.kind.isPic && !$0.isGap }.flatMap { [.init(t: $0.start, clip: true), .init(t: $0.end, clip: true)] }) { t = c.1 } else { t = s.stage.grid(t) }
        s.stage.seek(t)
    }

    private var amount = 0.0

    /// Things in the hand: along the timeline and to any other track of their kind. With Option copies go and the
    /// originals stay. They lie down over what is there; with gaps closed they go between the others.
    private func move(_ m: Moving, _ at: CGPoint) {
        copying = flags.contains(.option)
        var to = Landing(), note: String?, hint: String?
        // the track under the mouse
        if case .pic(let from) = m.grab.kind {
            let low = m.items.compactMap { if case .pic(let l) = $0.kind { l } else { nil } }.min() ?? from
            // alone on the highest track it can't go higher: there would only be an empty track under it
            let most = !copying && from > 1 && topPic.kind == .pic(from) && !items.contains { $0.row == m.grab.row && !$0.isGap && !m.ids.contains($0.id) } ? from : topPic.kind.lane + 1
            to.up = max(min(lane(at: at.y), most) - from, 1 - low)
            if let l = Set(m.items.compactMap { if case .pic(let l) = $0.kind { l + to.up } else { nil } }).first(where: { p.lockedLane($0) }) { note = L("\(sorts.name(l)) is locked", "Stopa \(sorts.name(l)) je zamčená"); to.up = 0 }
            // the clips of a Stack lie on the first track, that is where the file keeps them
            if m.items.contains(where: { $0.stack != nil }) { (hint, to.up) = (to.up == 0 || m.grab.owner != nil && lane(at: at.y) == from ? nil : L("a Stack stays on this track", "skupina drží na téhle stopě"), 0) }
            to.lane = m.items.contains { $0.stack != nil } ? 1 : from + to.up
        } else if case .sound(let from) = m.grab.kind {
            let low = m.items.compactMap { if case .sound(let l) = $0.kind { l } else { nil } }.min() ?? from
            let bottom = rows.last?.kind.lane ?? 1, alone = !copying && bottom == from && !items.contains { $0.row == m.grab.row && !m.ids.contains($0.id) }
            to.down = max(min(soundLane(at: at.y), alone ? from : bottom + 1) - from, 1 - low)
            if let l = Set(m.items.compactMap { if case .sound(let l) = $0.kind { l + to.down } else { nil } }).first(where: { p.lockedLane($0, sound: true) }) { note = L("\(sorts.name(l, sound: true)) is locked", "Stopa \(sorts.name(l, sound: true)) je zamčená"); to.down = 0 }
        }
        // held over a locked track nothing moves
        let raw = note == nil ? max(Double(at.x + ox - m.from.x) / px, -m.start) : 0
        to.by = raw
        let away = to.up != 0 || to.down != 0
        let ends = m.items.count > 1 ? [m.start, m.end, m.grab.start, m.grab.end] : [m.start, m.end]
        if note != nil { showSnap(nil) } else if let c = snap(ends.map { $0 + raw }, catching + (away || copying ? ends.map { .init(t: $0, clip: true) } : [])) { to.by += c.0; showSnap(c.1) } else { showSnap(nil); let hit = catching.filter(\.clip).map(\.t); to.by = Catching.free([m.start, m.end], by: raw, edges: hit, grid: s.stage.grid) }
        to.by = max(to.by, -m.start)
        // between the others?
        var line: (x: Double, lane: Int)?
        if note == nil, s.closeGaps, m.pics, let k = slot(m, to, time(at.x - Self.head)) {
            to.between = (k.after, k.before)
            line = (k.time, to.lane)
            to.by = raw
            showSnap(nil)
        }
        landing = to
        held = [:]
        for i in m.items {
            var h = Held(start: i.start + to.by, end: i.end + to.by)
            switch i.kind {
            case .pic(let l): h.y = y(of: l + to.up); h.h = self.h(of: l + to.up)
            case .sound(let l): h.y = y(ofSound: l + to.down); h.h = self.h(ofSound: l + to.down)
            case .words: if copying { h.y = top(rows[i.row]) }
            }
            if to.between != nil { h.y = (h.y ?? 0) - 5 }
            held[i.id] = h
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lift = to.up != 0 && !rows.contains { $0.kind == .pic(to.lane) } ? h(of: to.lane) + Self.between : 0
        dropLine.isHidden = line == nil
        dropLine.opacity = 1
        if let line {
            dropLine.frame = CGRect(x: x(line.x) - 1.5, y: y(of: line.lane) - 4, width: 3, height: h(of: line.lane) + 8)
            dropLine.cornerRadius = 1.5
        }
        // a track that isn't there yet
        let new = to.up != 0 && !rows.contains { $0.kind == .pic(to.lane) } ? y(of: to.lane) : to.down != 0 && !rows.contains { $0.kind == .sound(m.grab.kind.lane + to.down) } ? y(ofSound: m.grab.kind.lane + to.down) : nil
        fresh.isHidden = new == nil
        if let new { fresh.frame = CGRect(x: -6, y: new, width: wide + 12, height: m.grab.kind.isPic ? h(of: to.lane) : h(ofSound: m.grab.kind.lane + to.down)) }
        CATransaction.commit()
        place()
        let track = m.grab.kind.isPic ? sorts.name(to.lane) : m.grab.kind.isSound ? sorts.name(m.grab.kind.lane + to.down, sound: true) : nil
        let said = [new != nil ? L("new track", "nová stopa") : away ? track : nil, to.between == nil && abs(to.by) > 0.0005 ? frames(to.by) : nil, copying ? L("copy", "kopie") : nil, hint].compactMap { $0 }
        if let t = note ?? (said.isEmpty ? nil : said.joined(separator: ", ")) { say(t, at) } else { bubble.isHidden = true }
    }

    /// Gaps closed: the cut the things in the hand would come to, when they are over others. nil: they lie down freely.
    private func slot(_ m: Moving, _ to: Landing, _ t: Double) -> (after: UUID?, before: UUID?, time: Double)? {
        let rest = items.filter { $0.kind == .pic(to.lane) && !$0.isGap && (copying || !m.ids.contains($0.id)) }
        guard let last = rest.last else { return nil }
        // on V1 nothing lies loose behind the end
        if to.lane == 1, t > last.end { return (last.id, nil, last.end) }
        let a = m.start + to.by, b = m.end + to.by, over = rest.contains { $0.start < b - 0.001 && $0.end > a + 0.001 }
        guard over || rest.contains(where: { t >= $0.start && t < $0.end }) else { return nil }
        guard let n = rest.firstIndex(where: { t < ($0.start + $0.end) / 2 }) else { return (last.id, nil, last.end) }
        guard n > 0 else { return (nil, rest[0].id, rest[0].start) }
        let x = rest[n - 1], y = rest[n]
        return abs(t - x.end) < abs(t - y.start) ? (x.id, nil, x.end) : (nil, y.id, y.start)
    }

    /// An edge in the hand at this time. (Of a Stack of layers every layer it reaches goes along.)
    private func hold(_ i: Item, _ leading: Bool, _ t: Double) {
        guard i.stack?.parts.isEmpty == true else { held = [i.id: leading ? Held(start: t, end: i.end) : Held(start: i.start, end: t)]; return }
        held = [:]
        for m in items where m.owner == i.id {
            let atEdge = abs((leading ? m.start : m.end) - (leading ? i.start : i.end)) < 0.001
            if leading, atEdge || m.start < t { held[m.id] = Held(start: min(t, m.end - 0.01), end: m.end) }
            if !leading, atEdge || m.end > t { held[m.id] = Held(start: m.start, end: max(t, m.start + 0.01)) }
        }
    }
    /// The length of a thing written with the keyboard, its other edge stays (see LengthField).
    func write(_ i: Item, leading l: Bool) {
        let r = lengths(i, l).range, now = i.end - i.start, at = CGPoint(x: x(l ? i.start : i.end) + Self.head, y: top(rows[i.row]) - 40)
        func read(_ t: String) -> Double? { TypedLength.read(t, now: now, frame: s.stage.frame).map(r.clamp) }
        var last: Double?
        lengthField.open(now, at: at, in: bounds, note: L("+10 is ten frames", "+10 je deset snímků")) { [weak self] t in
            guard let self else { return "" }
            guard let v = read(t) else { (last, self.held) = (nil, [:]); self.place(); return "" }
            last = v
            self.hold(i, l, l ? i.end - v : i.start + v)
            self.place()
            self.peek(i, leading: l, by: l ? now - v : v - now)
            let asked = TypedLength.read(t, now: now, frame: self.s.stage.frame) ?? v
            return asked > v + 0.005 ? L("only \(v.secs) is there", "víc než \(v.secs) nemá") : self.frames(v - now)
        } end: { [weak self] keep in
            guard let self else { return }
            self.letGo()
            if keep, let last, abs(last - now) > 0.0005 { self.keepLength(i, l, last) }
            self.place()
        }
    }
    private func keepLength(_ i: Item, _ l: Bool, _ now: Double) {
        let closing = s.closeGaps, id = i.id
        switch i.kind {
        case .pic: s.arrange(L("Trim", "Zkrátit")) { $0.pull(id, leading: l, toLength: now, close: closing) }
        case .sound: s.arrange(L("Trim the sound", "Zkrátit zvuk")) { $0.pullSound(id, leading: l, toLength: now) }
        case .words: s.change(L("Caption timing", "Časování titulku"), settled: true) { q in q.cue(id) { c in if l { c.start = c.end - now } else { c.end = c.start + now } } }
        }
    }
    /// How long it can be when this edge is pulled. `most`: it is the footage that ends there.
    private func lengths(_ i: Item, _ l: Bool) -> (range: ClosedRange<Double>, most: Bool) {
        let len = i.end - i.start
        var r: ClosedRange<Double> = 0.1...36000, most = false
        switch i.thing {
        case .clip(let c): r = c.trimLengthRange(leading: l); most = true
        case .stack(let b): r = p.stackLengths(b.id, leading: l); most = true
        case .layer(let o): r = Piece.layer(o).lengths(leading: l, p.canvas.aspect); most = o.kind.isVideo
        case .sound(let a): r = 0.1...max(0.1, l ? len + a.inPoint / max(0.01, a.speed) : (a.sourceDuration - a.inPoint) / max(0.01, a.speed)); most = true
        case .words:
            let q = p.captionTracks[i.kind.lane].cues, n = q.firstIndex { $0.id == i.id } ?? 0
            r = 0.1...max(0.1, l ? i.end - (n > 0 ? q[n - 1].end : 0) : (n + 1 < q.count ? q[n + 1].start : 36000) - i.start)
        case .gap: break
        }
        // nothing starts before the video does (with gaps closed the rest of the track makes room instead)
        if l, !(i.kind.isPic && s.closeGaps) { r = min(r.lowerBound, i.end)...max(min(r.lowerBound, i.end), min(r.upperBound, i.end)) }
        return (r, most)
    }

    private func trim(_ i: Item, _ l: Bool, _ by: Double) {
        var d = by
        let e = l ? i.start : i.end
        if let c = snap([e + d], catching) { d += c.0; showSnap(c.1) } else { showSnap(nil); d = Catching.free([e], by: d, edges: catching.filter(\.clip).map(\.t), grid: s.stage.grid) }
        let len = i.end - i.start
        let (r, most) = lengths(i, l)
        let want = l ? len - d : len + d, now = r.clamp(want)
        d = l ? len - now : now - len
        amount = now
        hold(i, l, l ? i.start + d : i.end + d)
        place()
        peek(i, leading: l, by: d)
        let end = most && want > now + 0.01
        say(end ? L("No more footage here", "Dál už záběr nemá") : "\(frames(d)), \(L("now", "teď")) \(now.secs)", last)
    }

    private func frames(_ d: Double) -> String {
        let n = Int((d / s.stage.frame).rounded())
        if abs(d) >= 1 { return (n > 0 ? "+" : "-") + String(format: "%.2f s", abs(d)).replacingOccurrences(of: ".", with: L(".", ",")) }
        return (n > 0 ? "+" : n < 0 ? "-" : "") + Tongue.count(abs(n), ("frame", "frames"), ("snímek", "snímky", "snímků"))
    }
    private func say(_ t: String, _ at: CGPoint) { bubble.say(t, CGPoint(x: at.x, y: max(Self.ruler, at.y - 40)), in: bounds) }

    override func mouseUp(with e: NSEvent) {
        let d = drag, was = held, copy = copying, to = landing, moved = !held.isEmpty
        letGo()
        let closing = s.closeGaps
        switch d {
        case .press(let id, _, let add): if !add { s.picked = [id] }
        case .edge(let i, let l, _):
            guard !was.isEmpty, abs(amount - (i.end - i.start)) > 0.0005 else { break }
            keepLength(i, l, amount)
        case .roll(let a, let b, _):
            guard moved, abs(amount) > 0.0005 else { break }
            let by = amount
            let (x, y) = (clip(a, leading: false), clip(b, leading: true))
            s.arrange(L("Move the cut", "Posunout střih")) { $0.moveCut(x, y, by: by) }
        case .move(let m):
            guard moved else { break }
            if let k = to.between { s.tuck(m.ids, after: clip(k.after, leading: false), before: clip(k.before, leading: true), on: to.lane, up: to.up, copy: copy) }
            else if abs(to.by) > 0.0005 || to.up != 0 || to.down != 0 { s.carry(m.ids, by: to.by, up: to.up, down: to.down, copy: copy) }
        case .fade: s.keepPreview(L("Fade", "Náběh a doběh"), settled: true)
        case .join(let pull, _, _):
            if abs(amount - pull.now) > 1e-4 { s.keepPreview(L("Length of the transition", "Délka přechodu"), settled: true) } else { s.dropPreview() }
        case .button(let id, let all, _):
            guard let j = joints.first(where: { $0.id == id }), let f = plusSpot?.frame else { break }
            if all { pop(s.cutMenu(j), CGPoint(x: f.minX + Self.head, y: f.maxY + 4)) } else { s.transition(Session.lastCut, at: id) }
        case .keys(let ids, let k, _, _, _, let add):
            if begun, abs(amount) > 1e-6 { s.keepPreview(ids.count == 1 ? L("Move a keyframe", "Posunout keyframe") : L("Move keyframes", "Posunout keyframy"), still: true) }
            else if begun { s.dropPreview() }
            else if !add { s.pickedKeys = [k.id]; s.stage.seek(k.at) }
        case .bend: if begun { s.keepPreview(L("Speed curve", "Rychlostní křivka"), settled: true) }
        case .slip(let m):
            if !begun { if !flags.contains(.shift), !flags.contains(.command) { s.picked = [m.grab.id] } } else { s.slip(m.ids, by: amount) }
        default: break
        }
        if case .move = d, rows.count > 0 { stack() }
        place()
        // what is under the mouse now is known when it moves again
        NSCursor.arrow.set()
        setNear(.nothing)
        setHover(nil)
    }
    private func letGo() {
        slid = nil
        drag = nil
        puller?.invalidate(); puller = nil
        showSnap(nil)
        for l in [lasso, dropLine, fresh] { l.isHidden = true }
        lift = 0
        bubble.isHidden = true
        (held, copying, landing) = ([:], false, Landing())
        s.peek = nil
    }
    /// Esc with something in the hand: it goes back where it was.
    func putBack() -> Bool {
        switch drag {
        case .move, .edge, .roll: break
        case .fade, .join, .keys, .bend: s.dropPreview()
        case .line(let was, _, _): s.line = was; stack(); clampScroll()
        case .slip, .button: break
        default: return false
        }
        letGo()
        NSCursor.arrow.set()
        place()
        return true
    }

    private func side(_ c: Clip?, _ src: (Clip) -> Double, _ moves: Bool) -> Peek.Side? { c.map { Peek.Side(clip: $0, at: src($0), name: Files.name($0.mediaFile), moves: moves) } }
    /// The two frames at the edge in the hand, on any track.
    private func peek(_ i: Item, leading: Bool, by d: Double) {
        if let b = i.stack { return peek(b, leading: leading, by: d) }
        guard let c = i.clip else { return }
        let fr = s.stage.frame, row = items.filter { $0.row == i.row && !$0.isGap }, k = row.firstIndex { $0.id == i.id } ?? 0
        if leading {
            let a = k > 0 && row[k - 1].end >= i.start - Project.gapMin ? row[k - 1].clip : nil
            s.show(Peek(left: side(a, { $0.outPoint - fr * $0.speed }, false), right: side(c, { $0.trimmed(toLength: $0.duration - d, leading: true).inPoint }, true)))
        } else {
            let b = k + 1 < row.count && row[k + 1].start <= i.end + Project.gapMin ? row[k + 1].clip : nil
            s.show(Peek(left: side(c, { $0.trimmed(toLength: $0.duration + d, leading: false).outPoint - fr * $0.speed }, true), right: side(b, { $0.inPoint }, false)))
        }
    }
    /// The frame a whole Stack will begin or end with.
    private func peek(_ b: StackBlock, leading: Bool, by d: Double) {
        let fr = s.stage.frame
        guard let f = b.frame(at: leading ? d : b.length + d - fr) else { return }
        let side = Peek.Side(clip: f.clip, at: f.source, name: Files.name(f.clip.mediaFile), moves: true)
        s.show(leading ? Peek(right: side) : Peek(left: side))
    }
    private func peek(_ a: Item, _ b: Item, by d: Double) {
        guard a.clip != nil || b.clip != nil else { return }
        let fr = s.stage.frame
        s.show(Peek(left: side(a.clip, { $0.trimmed(toLength: $0.duration + d, leading: false).outPoint - fr * $0.speed }, true), right: side(b.clip, { $0.trimmed(toLength: $0.duration - d, leading: true).inPoint }, true)))
    }

    // MARK: The right button

    override func menu(for e: NSEvent) -> NSMenu? {
        let at = convert(e.locationInWindow, from: nil), sp = spot(at)
        var id: UUID?
        switch sp {
        case .item(let i), .edge(let i, _), .fade(let i, _), .slip(let i), .bend(let i, _), .sign(let i): id = i
        case .key(let owner, let key):
            if !s.pickedKeys.contains(key) { if !s.picked.contains(owner) { s.picked = [owner] }; s.pickedKeys = [key] }
            return s.keyMenu(owner)
        case .roll(_, let b), .join(let b, _), .plus(let b, _):
            // exactly on a cut it is about the cut, close to it also about the clip
            if let j = joints.first(where: { $0.id == b }) { s.pickCut(before: b); return s.menu(for: nil, at: time(at.x - Self.head), cut: j) }
        default: break
        }
        if let id, !s.picked.contains(id) { s.picked = [id] }
        if id != nil { s.pickedKeys = [] }
        let m = s.menu(for: id, at: time(at.x - Self.head), cut: id == nil ? nil : cut(near: at))
        // points of its speed curve
        var point: NSMenuItem?
        if case .bend(let id, let n) = sp, let p = item(id)?.clip?.speedCurve, n > 0, n < p.count - 1 {
            point = ClosureItem(L("Delete the point of the curve", "Smazat bod křivky")) { [self] in var q = p; q.remove(at: n); bend(id, q) }
        } else if let id, let q = bending(id, at, near: false) {
            point = ClosureItem(L("Add a point to the curve here", "Přidat sem bod křivky")) { [self] in bend(id, q) }
        }
        if let point { m.insertItem(point, at: 0); m.insertItem(.separator(), at: 1) }
        // on an edge: its exact place
        if case .edge(let id, let l) = sp, let i = item(id) {
            m.insertItem(ClosureItem(L("Exact length…", "Přesná délka…")) { [self] in write(i, leading: l) }, at: 0)
            m.insertItem(.separator(), at: 1)
        }
        return m
    }

    // MARK: Dropping

    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { draggingUpdated(i) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation {
        let at = convert(i.draggingLocation, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        dropLine.isHidden = false
        dropLine.opacity = 1
        dropLine.cornerRadius = 1.5
        fresh.isHidden = true
        defer { if fresh.isHidden || at.y > split { raise(0) } }
        if let (kind, _) = i.draggingPasteboard.string(forType: .string).flatMap(PanelDrag.read) {
            setHover(nil)
            switch kind {
            case .sound:
                let l = soundLane(at: at.y, landingFree(at), 1), r = rows.last { $0.kind.isSound }
                guard !p.lockedLane(l, sound: true) else { dropLine.isHidden = true; return [] }
                dropLine.frame = CGRect(x: x(landingFree(at)) - 1.5, y: y(ofSound: l) - 3, width: 3, height: h(ofSound: l) + 6)
                if l > r?.kind.lane ?? 1 { show(new: y(ofSound: l), h(ofSound: l)) }
            case .cut:
                guard let j = s.joint(near: time(at.x - Self.head), on: lane(at: at.y)) else { dropLine.isHidden = true; return [] }
                dropLine.frame = CGRect(x: x(j.time) - 1.5, y: y(of: j.lane) - 4, width: 3, height: h(of: j.lane) + 8)
            case .look, .effect:
                dropLine.isHidden = true
                guard let id = under(at) else { return [] }
                setHover(id)
            }
            return .copy
        }
        let to = landing(at, i.draggingPasteboard), (pics, sounds) = carried(i.draggingPasteboard)
        guard pics == 0 && sounds > 0 || !p.lockedLane(to.lane) else { dropLine.isHidden = true; return [] }
        if pics == 0, sounds > 0 {
            let l = soundLane(at: at.y, to.t, sounds)
            guard !p.lockedLane(l, sound: true) else { dropLine.isHidden = true; return [] }
            dropLine.frame = CGRect(x: x(to.t), y: y(ofSound: l), width: max(6, CGFloat(sounds * px)), height: h(ofSound: l))
            (dropLine.cornerRadius, dropLine.opacity) = (5, 0.45)
            if !rows.contains(where: { $0.kind == .sound(l) }) { show(new: y(ofSound: l), h(ofSound: l)) }
            return .copy
        }
        if to.insert { dropLine.frame = CGRect(x: x(to.t) - 1.5, y: y(of: to.lane) - 4, width: 3, height: h(of: to.lane) + 8) } else {
            // as long as it will be
            dropLine.frame = CGRect(x: x(to.t), y: y(of: to.lane), width: max(6, CGFloat((pics > 0 ? pics : 90 / px) * px)), height: h(of: to.lane))
            (dropLine.cornerRadius, dropLine.opacity) = (5, 0.45)
        }
        if !rows.contains(where: { $0.kind == .pic(to.lane) }) { show(new: y(of: to.lane), h(of: to.lane)); raise(h(of: to.lane) + Self.between) }
        return .copy
    }
    private func raise(_ by: CGFloat) { if lift != by { lift = by; place() } }
    private func show(new y: CGFloat, _ h: CGFloat) { fresh.isHidden = false; fresh.frame = CGRect(x: -6, y: y, width: wide + 12, height: h) }
    /// How long the footage from the panel is, pictures and sounds. (Files from the Finder nobody has opened yet.)
    private func carried(_ b: NSPasteboard) -> (Double, Double) {
        guard let text = b.string(forType: .string), text.hasPrefix(ShelfDrag.mark) else { return (0, 0) }
        let files = ShelfDrag.files(text), some = files.compactMap(s.shot)
        if files.contains(where: { GifItem.of($0) != nil }) { return (Defaults.layerLength, 0) }
        return (some.filter { $0.kind != .sound }.reduce(0) { $0 + $1.made().duration }, some.filter { $0.kind == .sound }.reduce(0) { $0 + ($1.to ?? $1.length) - ($1.from ?? 0) })
    }
    /// Where what is carried lands. An arrow, a GIF or a logo lies over the video: never on V1, and on a track that is free there.
    private func landing(_ at: CGPoint, _ b: NSPasteboard) -> (t: Double, lane: Int, insert: Bool) {
        guard !items.isEmpty, let text = b.string(forType: .string), text.hasPrefix(ShelfDrag.mark) else { return drop(at) }
        let files = ShelfDrag.files(text)
        guard !files.isEmpty, files.allSatisfy({ f in GifItem.of(f) != nil || s.shot(f)?.isWhole == true }) else { return drop(at) }
        flags = []
        let t = landingFree(at)
        return (t, p.freeLane(from: lane(at: at.y), t...(t + max(0.1, carried(b).0))), false)
    }
    private func doneDropping() { raise(0); for l in [dropLine, fresh] { l.isHidden = true }; dropLine.opacity = 1; setHover(nil) }
    override func draggingExited(_ i: NSDraggingInfo?) { doneDropping() }
    override func draggingEnded(_ i: NSDraggingInfo) { doneDropping() }

    /// The clip or the picture under the mouse, on any track.
    private func under(_ at: CGPoint) -> UUID? {
        let q = CGPoint(x: at.x - Self.head, y: at.y), at = row(at: at.y)
        guard let i = items.last(where: { !$0.isGap && !rows[$0.row].locked && q.x >= x($0.start) && q.x <= x($0.end) && $0.row == at }) else { return nil }
        if i.owner != nil || i.stack != nil { return i.whole }
        switch i.thing { case .clip: return i.id; case .layer(let o): return o.isMedia ? i.id : nil; default: return nil }
    }
    private func landingFree(_ at: CGPoint) -> Double {
        let t = max(0, time(at.x - Self.head))
        return snap([t], catches(but: []))?.1 ?? t
    }

    /// Where footage let go here lands: exactly here on this track, over what is there. With gaps closed and over
    /// something: at the nearest cut, the rest makes room.
    func drop(_ at: CGPoint) -> (t: Double, lane: Int, insert: Bool) {
        flags = []
        let l = items.isEmpty ? 1 : lane(at: at.y), t = max(0, time(at.x - Self.head)), here = items.filter { $0.kind == .pic(l) && !$0.isGap }
        if s.closeGaps, l == 1 || here.contains(where: { t >= $0.start && t < $0.end }) {
            let cuts = here.flatMap { [$0.start, $0.end] }
            // a place left empty on purpose can be filled
            if l > 1 || !items.contains(where: { $0.kind == .pic(1) && $0.isGap && t > $0.start && t < $0.end }) { return (cuts.min { abs($0 - t) < abs($1 - t) } ?? 0, l, true) }
        }
        return (landingFree(at), l, false)
    }

    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let at = convert(i.draggingLocation, from: nil), b = i.draggingPasteboard
        if let (kind, id) = b.string(forType: .string).flatMap(PanelDrag.read) {
            switch kind {
            case .sound: if let m = SoundLibrary.shared.items.first(where: { $0.id == id }) { s.add(m, at: landingFree(at), lane: at.y > split ? soundLane(at: at.y) : nil) }
            case .cut: s.transition(CutTransition(key: id), at: s.joint(near: time(at.x - Self.head), on: lane(at: at.y))?.id)
            case .look: if let u = under(at) { s.look(id == "none" ? nil : id, on: [u]) }
            case .effect: if let u = under(at), let k = FXKind(rawValue: id) { s.effect(k, on: [u]) }
            }
            return true
        }
        let to = landing(at, b), sound = at.y > split ? soundLane(at: at.y) : nil
        if let text = b.string(forType: .string), text.hasPrefix(ShelfDrag.mark) {
            if let g = ShelfDrag.files(text).lazy.compactMap(GifItem.of).first { s.addGif(g, at: to.t, lane: to.lane); return true }
            s.put(ShelfDrag.files(text).compactMap(s.shot), at: to.t, how: .track(to.lane, insert: to.insert), sound: sound)
            return true
        }
        guard let urls = b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        s.bring(urls, at: to.t, how: .track(to.lane, insert: to.insert), sound: sound)
        return true
    }
}

/// Footage dragged from the panel.
enum ShelfDrag {
    static let mark = "bombocut-shots:"
    static func text(_ files: [String]) -> String { mark + files.joined(separator: "|") }
    static func files(_ t: String) -> [String] { t.dropFirst(mark.count).split(separator: "|").map(String.init) }
}

// MARK: - Layers

/// One thing on the timeline.
final class Box: CALayer {
    enum What {
        case gap
        case clip(Clip, name: String, head: Double)
        /// `cut`: how much of its start is just being taken away.
        case layer(Overlay, cut: Double)
        case words(String, off: Bool)
        case stack(StackBlock, head: Double)
        /// `duck`: where it goes down under someone's words.
        case sound(AudioItem, head: Double, moved: Bool, duck: AutoMixDuck?)
    }
    /// Whether a clip is heard: its own sound, one that only its track keeps quiet, or a clip turned down to nothing whose
    /// sound is nowhere else either.
    enum Voice: Equatable {
        case none, own(Double), hushed(Double), off
        var sounds: Bool { switch self { case .own, .hushed: true; default: false } }
    }
    /// How it is drawn: with pictures or only as a block of color.
    /// `sunk`: how much of its top is out of sight, the name stays under that.
    struct Skin { var pictures: Bool, fill: NSColor, voice: Voice, sunk: CGFloat }
    static let still: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "sublayers": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(),
                                            "borderColor": NSNull(), "borderWidth": NSNull(), "opacity": NSNull(), "frame": NSNull(), "path": NSNull(), "zPosition": NSNull(), "string": NSNull(), "foregroundColor": NSNull()]
    private let tiles = CALayer(), wave = CAShapeLayer(), fade = CAShapeLayer(), beats = CAShapeLayer(), plate = CALayer(), label = CATextLayer(), ring = CALayer(), grip = CALayer(), grip2 = CALayer()
    /// Diamonds of the keyframes at the bottom on something dark, so they are seen on any picture. Picked ones are lime
    /// with a white edge, the one under the playhead is white with a lime edge.
    private let shade = CAShapeLayer(), diamonds = CAShapeLayer(), halo = CAShapeLayer(), lit = CAShapeLayer(), core = CAShapeLayer()
    private struct Mark { var id: UUID, x: CGFloat, r: CGFloat, picked: Bool }
    private var spots: [Mark] = []
    /// The curve of its speed over the pictures, and the point of it under the mouse.
    private var bend: BendLayer?
    var bendOver: Int?, bendEnds = Bend.Ends()
    private let mute = CALayer()
    private var waveKey = "", textKey = "", textWidth: CGFloat = 0

    override init() {
        super.init()
        actions = Self.still
        cornerRadius = 5
        for l in [tiles, wave, beats, fade, plate, label, ring, grip, grip2] as [CALayer] { l.actions = Self.still; addSublayer(l) }
        tiles.masksToBounds = true
        masksToBounds = true
        ring.cornerRadius = 5
        ring.zPosition = 5
        label.zPosition = 4
        plate.zPosition = 3
        plate.cornerRadius = 4
        plate.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
        label.truncationMode = .end
        mute.actions = Self.still
        mute.zPosition = 4
        mute.isHidden = true
        addSublayer(mute)
        for g in [grip, grip2] { g.cornerRadius = 4; g.zPosition = 6; g.bounds.size = CGSize(width: 8, height: 8) }
        let lime = NSColor(srgbRed: 0.894, green: 1, blue: 0.353, alpha: 1)
        for (l, color) in [(shade, NSColor.black.withAlphaComponent(0.88)), (diamonds, .white), (halo, .white), (lit, lime), (core, .white)] {
            l.actions = Self.still
            l.zPosition = 7
            l.fillColor = color.cgColor
            l.isHidden = true
            addSublayer(l)
        }
    }

    var hasKeys: Bool { !spots.isEmpty }
    /// `small`: they are only shown, the clip isn't selected.
    func keys(_ all: [(id: UUID, x: CGFloat)], picked: Set<UUID>, over: UUID?, small: Bool) {
        spots = all.filter { $0.x > -3 && $0.x < bounds.width + 3 }.map { k in
            let on = picked.contains(k.id), r: CGFloat = k.id == over ? 7 : on ? 6 : small ? 4 : 5
            // (one at the very edge stays whole)
            return Mark(id: k.id, x: min(max(k.x, r + 3), max(r + 3, bounds.width - r - 3)), r: r, picked: on)
        }
        light(nil, near: 0)
    }
    /// Where the diamond of a keyframe is.
    func spot(_ id: UUID) -> CGPoint? { spots.first { $0.id == id }.map { CGPoint(x: $0.x, y: bounds.height - 10) } }
    func light(_ x: CGFloat?, near: CGFloat) {
        let y = bounds.height - 10
        func path(_ some: [Mark], _ more: CGFloat, _ whole: [Mark] = []) -> CGPath? {
            guard !some.isEmpty || !whole.isEmpty else { return nil }
            let p = CGMutablePath()
            for (n, s) in (some + whole).enumerated() {
                let d: CGFloat = n < some.count ? s.r + more : s.r
                p.addLines(between: [CGPoint(x: s.x, y: y - d), CGPoint(x: s.x + d, y: y), CGPoint(x: s.x, y: y + d), CGPoint(x: s.x - d, y: y)])
                p.closeSubpath()
            }
            return p
        }
        let here = spots.filter { s in !s.picked && (x.map { abs(s.x - $0) < max(near, 1.5) } ?? false) }, ids = Set(here.map(\.id))
        let plain = spots.filter { !$0.picked && !ids.contains($0.id) }
        for (l, p) in [(shade, path(spots, 2.2)), (diamonds, path(plain, 0)), (halo, path(spots.filter(\.picked), 0.8)), (lit, path(spots.filter(\.picked), -1.4, here)), (core, path(here, -2.6))] {
            l.isHidden = p == nil
            l.path = p
        }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func forget() { waveKey = ""; textKey = ""; mute.contents = nil }

    @MainActor
    func show(_ w: What, _ f: CGRect, skin: Skin, px: Double, seen: ClosedRange<CGFloat>, picked: Bool, over: Bool, bad: Bool, scale: CGFloat) {
        frame = f
        ring.frame = bounds
        ring.borderWidth = picked ? 2 : over ? 1 : 0
        ring.borderColor = (picked ? Ink.nsPick : Ink.nsText.withAlphaComponent(0.4)).cgColor
        let from = max(0, seen.lowerBound - f.minX), to = min(f.width, seen.upperBound - f.minX)
        var text = "", dark = true, line: CGFloat = 0, film = f.height
        let low = Lanes.isLow(Double(f.height)), thin = f.height < 26, ink = Ink.wave(on: skin.fill, dark: Self.dark).cgColor
        opacity = 1
        // hidden, silent or not the one that plays alone: it goes dark, its name stays to be read
        var isOff = false
        mute.isHidden = true
        label.opacity = 1; plate.opacity = 1
        grip.isHidden = true; grip2.isHidden = true; fade.isHidden = true; beats.isHidden = true
        bend?.isHidden = true
        switch w {
        case .gap:
            // nothing is there, it only shows that it can be picked
            backgroundColor = picked ? Ink.nsPick.withAlphaComponent(0.12).cgColor : NSColor.clear.cgColor
            hide()
            return
        case .clip(let c, let name, let head):
            backgroundColor = skin.fill.cgColor
            isOff = c.isOff
            let rt = c.retime, high = skin.voice.sounds ? CGFloat(Lanes.wave(Double(f.height), pictures: skin.pictures)) : 0
            film = f.height - high
            if skin.pictures { tile(c.mediaFile, CGRect(x: 0, y: 0, width: f.width, height: film), c.aspect ?? 1.78, from...max(from, to)) { x in rt.source(atLocal: max(0, Double(x) / px + head)) } } else { tiles.isHidden = true }
            let (gain, faint): (Double, Bool) = switch skin.voice { case .own(let v): (v, false); case .hushed(let v): (v, true); default: (0, false) }
            if high > 0 { draw(c.mediaFile, CGRect(x: 0, y: film, width: f.width, height: high), from, to, "\(c.id)\(c.inPoint)\(c.speed)\(head)", gain: gain, color: ink, px) { rt.source(atLocal: $0 + head) } } else { wave.isHidden = true; waveKey = "" }
            wave.opacity = faint ? 0.35 : 1
            dark = skin.pictures || Self.dark
            text = name + ((c.hasCurve ? c.isSpeedChanged ? L("curve", "křivka") : nil : c.speedLabel).map { "  \($0)" } ?? "") + (c.fxs.isEmpty && c.filter == nil ? "" : "  fx")
        case .stack(let b, let head):
            backgroundColor = skin.fill.cgColor
            isOff = b.isOff
            let high = skin.voice.sounds ? CGFloat(Lanes.wave(Double(f.height), pictures: skin.pictures)) : 0
            film = f.height - high
            func at(_ x: CGFloat) -> Double { Double(x) / px + head }
            if skin.pictures { tile(CGRect(x: 0, y: 0, width: f.width, height: film), 1.78, from...max(from, to)) { x in b.frame(at: at(x)).map { ($0.clip.mediaFile, $0.source) } } } else { tiles.isHidden = true }
            if high > 0 { draw(b, CGRect(x: 0, y: film, width: f.width, height: high), from, to, head, color: ink, px) } else { wave.isHidden = true; waveKey = "" }
            wave.opacity = 1
            // where one clip in it ends and another begins
            let p = CGMutablePath()
            for q in b.parts.dropFirst() { let x = CGFloat((q.start - head) * px); if x > 2, x < f.width - 2 { p.addRect(CGRect(x: x - 0.75, y: 0, width: 1.5, height: film)) } }
            beats.isHidden = false
            beats.path = p
            beats.fillColor = NSColor.black.withAlphaComponent(0.55).cgColor
            dark = skin.pictures || Self.dark
            text = b.name
        case .layer(let o, let cut):
            isOff = o.isOff
            if let file = o.kind.mediaFile {
                backgroundColor = skin.fill.cgColor
                if skin.pictures { tile(file, bounds, o.aspect ?? 1.78, from...max(from, to)) { x in o.sourceTime(at: o.start + max(0, Double(x) / px + cut)) } } else { tiles.isHidden = true }
                dark = skin.pictures || Self.dark
                text = Files.name(file)
            } else {
                tiles.isHidden = true
                backgroundColor = (o.isAdjustment ? Ink.nsStripes : skin.fill).cgColor
                text = o.isAdjustment ? Tool.layer.name : (o.kind.isSticker ? loc(o.title) : o.title).replacingOccurrences(of: "\n", with: " ")
                dark = Self.dark
            }
            wave.isHidden = true
            line = 0
        case .words(let t, let off):
            tiles.isHidden = true; wave.isHidden = true
            backgroundColor = skin.fill.cgColor
            isOff = off
            text = t.replacingOccurrences(of: "\n", with: " ")
            dark = Self.dark
            line = 4
        case .sound(let a, let head, let moved, let duck):
            tiles.isHidden = true
            backgroundColor = skin.fill.cgColor
            wave.opacity = 1
            isOff = a.isOff
            let h = moved ? 0 : head
            if thin { wave.isHidden = true; waveKey = "" } else { draw(a.file, bounds.insetBy(dx: 0, dy: 3), from, to, "\(a.id)\(a.inPoint)\(a.speed)\(h)\(moved ? 0 : duck?.hashValue ?? 0)", gain: a.volume, color: ink, px,
                 quieter: moved ? nil : duck.map { d in let low = pow(10, -abs(d.depthDB) / 20), t0 = a.start + h; return { x in let t = t0 + x; return d.spans.contains { t > $0.start - 0.1 && t < $0.end + 0.3 } ? low : 1 } }) { a.inPoint + ($0 + h) * a.speed } }
            text = a.name
            dark = Self.dark
            if a.beatsOn == true, !low {
                let p = CGMutablePath(), by = moved ? 0 : a.start + head
                if !moved { p.add(beatsOf: a, shifted: by, px: px, seen: min(from, to) - 1...to + 1, high: f.height) }
                beats.isHidden = false
                beats.path = p
                beats.fillColor = Ink.nsPick.cgColor
            }
            // the fades and the grips for them
            let fd = a.fades, i = CGFloat(fd.in * px), o = CGFloat(fd.out * px)
            if i > 1 || o > 1 {
                let p = CGMutablePath()
                p.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: i, y: 0), CGPoint(x: 0, y: f.height)]); p.closeSubpath()
                p.addLines(between: [CGPoint(x: f.width, y: 0), CGPoint(x: f.width - o, y: 0), CGPoint(x: f.width, y: f.height)]); p.closeSubpath()
                fade.isHidden = false
                fade.path = p
                fade.fillColor = NSColor.black.withAlphaComponent(0.35).cgColor
            }
            if (picked || over) && f.width > 40 && !low {
                grip.isHidden = false; grip2.isHidden = false
                for g in [grip, grip2] { g.backgroundColor = NSColor.white.cgColor }
                grip.position = CGPoint(x: min(f.width - 6, i + 6), y: 6)
                grip2.position = CGPoint(x: max(6, f.width - o - 6), y: 6)
            }
        }
        // its file can't be read: orange around it and under its name, the pictures from before go dark
        borderWidth = bad ? 1.5 : 0
        borderColor = Ink.nsWarn.cgColor
        tiles.opacity = (bad ? 0.35 : 1) * (isOff ? 0.35 : 1)
        if isOff {
            wave.opacity *= 0.35
            backgroundColor = backgroundColor.flatMap { $0.copy(alpha: $0.alpha * 0.35) }
            label.opacity = 0.75
        }
        bend?.opacity = isOff ? 0.35 : 1
        if bad { text = "⚠︎ " + text; dark = false }
        plate.backgroundColor = (bad ? Ink.nsWarn : NSColor.black.withAlphaComponent(0.5)).cgColor
        // the name stays in sight while a long clip goes past the edge
        // (beside the grip of a fade, which comes under the mouse)
        let aside: CGFloat = { if case .sound = w, !low, f.width > 60 { return 8 }; return 0 }()
        var lx = max(7 + aside, 7 - f.minX), lw = f.width - lx - 6
        if case .stack = w { lw -= StackFrame.sign.width + 2 }
        let ly = low ? ((f.height - 14) / 2).rounded(.down) : min(4 + skin.sunk, max(4, f.height - 20))
        if skin.voice == .off, lw > 12, f.height > 16 {
            // (nothing of it is heard anywhere: a small sign instead of an empty strip)
            mute.isHidden = false
            mute.contentsScale = scale
            if mute.contents == nil || muteDark != dark { mute.contents = Self.muted(dark, scale); muteDark = dark }
            mute.frame = CGRect(x: lx - 2, y: ly, width: 14, height: 14)
            lx += 15; lw -= 15
        }
        label.isHidden = lw < (line == 4 ? 9 : 18)
        label.frame = CGRect(x: lx, y: ly, width: max(0, lw), height: 16)
        // (words of captions are cut by the edge of the block: dots would take the place of what can be read)
        if case .words = w { label.truncationMode = .none } else { label.truncationMode = .end }
        let k = "\(text)\(dark)\(scale)"
        if k != textKey {
            textKey = k
            label.contentsScale = scale
            label.string = text
            label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            label.fontSize = 11
            label.foregroundColor = (dark ? NSColor.white : NSColor.black.withAlphaComponent(0.8)).cgColor
            textWidth = ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width)
        }
        // over pictures it needs something dark under it
        // (over a wave only as much as the words need)
        let heard = { if case .sound = w { return !wave.isHidden }; return false }()
        if heard, !bad { plate.backgroundColor = skin.fill.withAlphaComponent(isOff ? 0.35 : 0.78).cgColor }
        let over = bad || heard || skin.pictures && { if case .clip = w { return true }; if case .stack = w { return true }; if case .layer(let o, _) = w { return o.kind.mediaFile != nil }; return false }()
        plate.isHidden = !over || (label.isHidden || text.isEmpty) && mute.isHidden
        if over {
            let from = mute.isHidden ? lx - 4 : mute.frame.minX - 2
            plate.frame = CGRect(x: from, y: label.frame.minY - 1, width: (label.isHidden ? mute.frame.maxX : lx + min(textWidth, label.frame.width) + 2) + 2 - from, height: 16)
        }
        if case .clip(let c, _, let head) = w, c.hasCurve, !c.still, f.width > 8, Lanes.hasCurve(film: Double(film)) {
            let b = bend ?? { let n = BendLayer(); bend = n; insertSublayer(n, above: tiles); return n }(), r = CGRect(x: 0, y: 0, width: f.width, height: film)
            b.isHidden = false
            // (with a point of it in the hand the name makes room)
            if bendOver != nil { label.isHidden = true; plate.isHidden = true }
            b.show(c, c.retime, head: head, px: px, r, seen: (seen.lowerBound - f.minX)...(seen.upperBound - f.minX), name: plate.isHidden ? 0 : plate.frame.maxX, picked: picked, over: bendOver, ends: bendEnds, scale: scale)
            // (and it steps back when points of the curve lie where it is)
            if !plate.isHidden, !bad, b.spots.contains(where: { plate.frame.insetBy(dx: -3, dy: -1).contains($0) }) { label.opacity = 0.5; plate.opacity = 0 }
        }
    }

    private var muteDark = false
    /// A speaker that is crossed out, light or dark.
    private static func muted(_ light: Bool, _ scale: CGFloat) -> CGImage? {
        let c = (light ? NSColor.white : .black).withAlphaComponent(0.85), look = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold).applying(.init(paletteColors: [c, c, c]))
        guard let i = NSImage(systemSymbolName: "speaker.slash.fill", accessibilityDescription: nil)?.withSymbolConfiguration(look),
              let q = CGContext(data: nil, width: Int(14 * scale), height: Int(14 * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        q.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: q, flipped: false)
        i.draw(in: CGRect(x: 7 - i.size.width / 2, y: 7 - i.size.height / 2, width: i.size.width, height: i.size.height))
        NSGraphicsContext.restoreGraphicsState()
        return q.makeImage()
    }
    private static var dark: Bool { NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private func hide() { tiles.isHidden = true; mute.isHidden = true; wave.isHidden = true; label.isHidden = true; plate.isHidden = true }

    @MainActor
    private func tile(_ file: String, _ r: CGRect, _ aspect: Double, _ seen: ClosedRange<CGFloat>, _ time: (CGFloat) -> Double) { tile(r, aspect, seen) { (file, time($0)) } }
    @MainActor
    private func tile(_ r: CGRect, _ aspect: Double, _ seen: ClosedRange<CGFloat>, _ frame: (CGFloat) -> (file: String, time: Double)?) {
        tiles.isHidden = false
        tiles.frame = r
        let w = max(22, (r.height * CGFloat(max(0.4, min(2.4, aspect)))).rounded())
        let a = Int(seen.lowerBound / w), b = max(a, Int((seen.upperBound / w).rounded(.up)))
        var have = tiles.sublayers ?? []
        while have.count < b - a {
            let l = CALayer()
            l.actions = Self.still
            l.contentsGravity = .resizeAspectFill
            l.masksToBounds = true
            tiles.addSublayer(l)
            have.append(l)
        }
        for (n, l) in have.enumerated() {
            guard n < b - a else { l.isHidden = true; continue }
            let x = CGFloat(a + n) * w
            l.isHidden = false
            l.frame = CGRect(x: x, y: 0, width: w + 1, height: r.height)
            l.contents = frame(min(x + w / 2, r.width)).flatMap { ThumbnailCache.shared.image(file: $0.file, at: $0.time) }
        }
    }

    /// The sound of a whole Stack, clip by clip.
    @MainActor
    private func draw(_ b: StackBlock, _ r: CGRect, _ from: CGFloat, _ to: CGFloat, _ head: Double, color: CGColor, _ px: Double) {
        wave.isHidden = false
        wave.frame = r
        wave.fillColor = color
        let all = b.parts.map { x in (part: x, rt: x.clip.retime, peaks: x.clip.still || x.clip.volume < 0.0005 ? nil : WaveformCache.shared.peaks(x.clip.mediaFile)) }
        let step: CGFloat = 3, a = (max(0, from - 300) / 600).rounded(.down) * 600, end = min(r.width, ((to + 300) / 600).rounded(.up) * 600)
        let sound = all.map { "\($0.part.clip.id)\($0.part.start)\($0.part.clip.inPoint)\($0.part.clip.duration)\($0.part.clip.volume)\($0.peaks?.count ?? 0)" }.joined()
        let key = "\(sound)|\(head)|\(b.volume)|\(px)|\(a)|\(end)|\(r.width)|\(r.height)"
        guard key != waveKey else { return }
        waveKey = key
        let p = CGMutablePath(), mid = r.height / 2, rate = WaveformCache.rate
        var x = a, n = 0
        while x < end {
            let t = Double(x) / px + head
            while n + 1 < all.count, t >= all[n + 1].part.start { n += 1 }
            defer { x += step }
            guard all.indices.contains(n), let peaks = all[n].peaks, !peaks.isEmpty, t >= all[n].part.start, t < all[n].part.start + all[n].part.clip.duration else { continue }
            let rt = all[n].rt, start = all[n].part.start
            let i = Int(rt.source(atLocal: t - start) * rate), j = max(i + 1, Int(rt.source(atLocal: t - start + Double(step) / px) * rate))
            var top: Float = 0, k = max(0, i)
            let stride = max(1, (j - i) / 40)
            while k < min(peaks.count, j) { top = max(top, peaks[k]); k += stride }
            let loud = Double(top) * all[n].part.clip.volume * b.volume, h = max(1, min(r.height - 2, CGFloat(loud) * (r.height - 2)))
            p.addRect(CGRect(x: x, y: mid - h / 2, width: 2, height: h))
        }
        wave.path = p
    }

    @MainActor
    private func draw(_ file: String, _ r: CGRect, _ from: CGFloat, _ to: CGFloat, _ id: String, gain: Double, color: CGColor, _ px: Double, quieter: ((Double) -> Double)? = nil, _ time: (Double) -> Double) {
        guard let peaks = WaveformCache.shared.peaks(file), !peaks.isEmpty, to > from else { wave.isHidden = true; waveKey = ""; return }
        wave.isHidden = false
        wave.frame = r
        wave.fillColor = color
        // a little more than is seen, so scrolling doesn't draw it every time
        let step: CGFloat = 3, a = (max(0, from - 300) / 600).rounded(.down) * 600, b = min(r.width, ((to + 300) / 600).rounded(.up) * 600)
        let key = "\(id)|\(px)|\(a)|\(b)|\(r.width)|\(r.height)|\(gain)|\(peaks.count)"
        guard key != waveKey else { return }
        waveKey = key
        let p = CGMutablePath(), mid = r.height / 2, rate = WaveformCache.rate
        var x = a
        while x < b {
            let i = Int(time(Double(x) / px) * rate), j = max(i + 1, Int(time(Double(x + step) / px) * rate))
            var top: Float = 0
            var k = max(0, min(i, j)), stride = max(1, abs(j - i) / 40)
            if stride < 1 { stride = 1 }
            while k < min(peaks.count, max(i, j)) { top = max(top, peaks[k]); k += stride }
            let h = max(1, min(r.height - 2, CGFloat(Double(top) * gain * (quieter?(Double(x) / px) ?? 1)) * (r.height - 2)))
            p.addRect(CGRect(x: x, y: mid - h / 2, width: 2, height: h))
            x += step
        }
        wave.path = p
    }
}

final class RulerLayer: CALayer {
    private var ox: CGFloat = 0, px = 80.0, ink = NSColor.gray, line = NSColor.gray.cgColor, step = 1.0, fps = 30.0, parts = 4
    private var range: ClosedRange<Double>?, pick = NSColor.gray.cgColor
    override init() { super.init(); actions = Box.still; needsDisplayOnBoundsChange = true }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func show(ox: CGFloat, px: Double, back: CGColor, ink: NSColor, line: CGColor, frame f: Double, range: ClosedRange<Double>?, pick: CGColor) {
        (self.ox, self.px, self.ink, self.line, self.range, self.pick) = (ox, px, ink.usingColorSpace(.sRGB) ?? ink, line, range, pick)
        fps = (1 / f).rounded()
        // under a second in steps that fill whole seconds, or the numbers would jump
        let n = Int(fps), few = (1..<max(2, n)).filter { n % $0 == 0 }
        step = (few.map { f * Double($0) } + [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]).first { $0 * px >= 72 } ?? 3600
        let many = Int((step / f).rounded())
        parts = step >= 1 ? 4 : many <= 6 ? many : [4, 5, 3, 2].first { many % $0 == 0 } ?? 1
        backgroundColor = back
        setNeedsDisplay()
    }
    override func draw(in c: CGContext) {
        let first = Int((Double(ox) / px / step).rounded(.down)), last = Int((Double(ox + bounds.width) / px / step).rounded(.up))
        c.setFillColor(line)
        c.fill(CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1))
        if let range {
            c.setFillColor(pick)
            c.fill(CGRect(x: CGFloat(range.lowerBound * px) - ox, y: bounds.height - 3, width: CGFloat((range.upperBound - range.lowerBound) * px), height: 3))
            c.setFillColor(line)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        for k in max(0, first)...max(0, last) {
            let t = Double(k) * step, x = (CGFloat(t * px) - ox).rounded()
            c.fill(CGRect(x: x, y: 8, width: 1, height: bounds.height - 8))
            for q in 1..<max(1, parts) { c.fill(CGRect(x: (x + CGFloat(step * px) * CGFloat(q) / CGFloat(parts)).rounded(), y: bounds.height - 6, width: 1, height: 6)) }
            // under a second it counts frames
            let whole = (t + 0.0001).rounded(.down), fr = Int(((t - whole) * fps).rounded())
            let s = step < 1 && fr > 0 ? "+\(fr)" : (t + 0.0001).clock
            (s as NSString).draw(at: CGPoint(x: x + 5, y: 6), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: ink])
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// How much, next to the mouse.
final class Bubble: NSView {
    private let text = NSTextField(labelWithString: "")
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer!.cornerRadius = 6
        text.font = .systemFont(ofSize: 12, weight: .medium)
        text.textColor = .white
        addSubview(text)
        layer!.zPosition = 50
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func say(_ t: String, _ at: CGPoint, in b: CGRect) {
        text.stringValue = t
        text.sizeToFit()
        let w = text.frame.width + 18
        frame = CGRect(x: min(max(4, at.x + 12), b.width - w - 4), y: at.y, width: w, height: 26)
        text.frame.origin = CGPoint(x: 9, y: (26 - text.frame.height) / 2)
        layer!.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        isHidden = false
    }
}
