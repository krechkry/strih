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

/// The timeline: pictures on V1, V2, V3 from the bottom up, sounds on A1, A2 under them, captions on top. Every picture
/// track is the same. Drawn with layers for what is seen and nothing for the rest, so it stays quick with hundreds of
/// clips.
@MainActor
final class TimelineView: NSView {
    let s: Session
    static let head: CGFloat = 92, ruler: CGFloat = 26, edge: CGFloat = 8, pad: CGFloat = 9, between: CGFloat = 4
    /// The least room above the highest track, to carry things to a new one.
    static let over: CGFloat = 26

    enum Kind: Hashable {
        case words(Int), pic(Int), sound(Int)
        var isPic: Bool { if case .pic = self { true } else { false } }
        var isSound: Bool { if case .sound = self { true } else { false } }
        var lane: Int { switch self { case .words(let n), .pic(let n), .sound(let n): n } }
        /// What the track is called.
        var name: String? { switch self { case .words: nil; case .pic(let n): Project.name(n); case .sound(let n): Project.name(n, sound: true) } }
    }
    struct Row { var kind: Kind; var y: CGFloat; var h: CGFloat; var locked = false }
    /// What a thing is and so how it looks.
    enum Thing { case gap, clip(Clip), layer(Overlay), words(String, off: Bool), sound(AudioItem) }
    struct Item {
        var id: UUID, row: Int, start: Double, end: Double, kind: Kind, thing: Thing
        var isGap: Bool { if case .gap = thing { true } else { false } }
        var clip: Clip? { if case .clip(let c) = thing { c } else { nil } }
    }

    private(set) var rows: [Row] = []
    private(set) var items: [Item] = []
    private var kinds: [Kind] = [], lockedRows: Set<Kind> = []
    /// What a drag shows before it is let go. Nothing else on the timeline moves. `y`: another track.
    private struct Held { var start: Double, end: Double, y: CGFloat? = nil, h: CGFloat? = nil }
    private var held: [UUID: Held] = [:]
    /// The originals stay where they are and copies move.
    private var copying = false
    private(set) var px = 80.0
    private(set) var ox: CGFloat = -TimelineView.pad
    private var oy: CGFloat = 0
    private var fitted = false
    /// How wide it was the last time.
    private var laid = 0.0
    /// The person hasn't zoomed: the whole video stays in sight as it grows or gets short.
    private var whole = true

    private let board = CALayer(), bands = CALayer(), stuff = CALayer(), top = CALayer()
    private let rulerLayer = RulerLayer(), playhead = CALayer(), knob = CAShapeLayer(), snapLine = CALayer(), dropLine = CALayer(), marked = CALayer(), lasso = CALayer(), fresh = CALayer(), cutLine = CALayer()
    private var boxes: [UUID: Box] = [:]
    private let joins = CALayer()
    /// Transitions as they lie on the cuts, to click on.
    private var joinSpots: [(id: UUID, frame: CGRect)] = []
    private var joints: [Project.Joint] = []
    private let heads: TrackHeads
    private let bubble = Bubble()
    private var bag: Set<AnyCancellable> = []
    private var dirty = false

    init(_ s: Session) {
        self.s = s
        heads = TrackHeads(s)
        super.init(frame: .zero)
        wantsLayer = true
        layer!.masksToBounds = true
        for l in [board, bands, stuff, joins, top, snapLine, dropLine, marked, playhead, lasso, fresh, cutLine] { l.actions = Box.still }
        board.masksToBounds = true
        layer!.addSublayer(board)
        board.addSublayer(bands)
        board.addSublayer(marked)
        board.addSublayer(fresh)
        board.addSublayer(stuff)
        board.addSublayer(joins)
        board.addSublayer(rulerLayer)
        board.addSublayer(top)
        for l in [cutLine, snapLine, dropLine, playhead, lasso] { top.addSublayer(l) }
        cutLine.cornerRadius = 1.5
        playhead.addSublayer(knob)
        knob.actions = Box.still
        snapLine.isHidden = true; dropLine.isHidden = true; lasso.isHidden = true; fresh.isHidden = true
        lasso.borderWidth = 1
        fresh.cornerRadius = 5
        fresh.borderWidth = 1
        heads.clipsToBounds = true
        addSubview(heads)
        addSubview(bubble)
        bubble.isHidden = true
        s.zoom.view = self
        s.stage.ticks.append { [weak self] t in self?.tick(t) }
        ThumbnailCache.shared.objectWillChange.sink { [weak self] in self?.later() }.store(in: &bag)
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
            _ = (s.p, s.picked, s.range, s.snapping, s.closeGaps, Grants.shared.bad)
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { guard let self else { return }; self.watch(); self.refresh() } }
        }
        refresh()
    }
    private func later() {
        guard !dirty else { return }
        dirty = true
        DispatchQueue.main.async { MainActor.assumeIsolated { self.dirty = false; self.place() } }
    }

    // MARK: What is where

    var p: Project { s.p }
    private func x(_ t: Double) -> CGFloat { CGFloat(t * px) - ox }
    private func time(_ x: CGFloat) -> Double { Double(x + ox) / px }
    private var wide: CGFloat { max(1, bounds.width - Self.head) }
    /// The end of the last thing on it.
    private var length: Double { items.map(\.end).max() ?? 0 }

    /// How high the tracks are: all of the same kind the same, lower when there are more of them than fit.
    private var high: (words: CGFloat, pic: CGFloat, sound: CGFloat) = (24, 64, 44)

    func refresh() {
        let p = p, A = p.canvas.aspect, pic = p.picture, sounds = p.soundLanes
        kinds = p.captionTracks.indices.filter { !p.captionTracks[$0].cues.isEmpty }.map { .words($0) }
        kinds += (1...pic.top).reversed().map { .pic($0) }
        kinds += (1...max(1, sounds.values.max() ?? 1)).map { .sound($0) }
        lockedRows = p.tracks.map { t in Set(kinds.filter { k in k.name.map(t.locked.contains) ?? false }) } ?? []
        for a in p.audio where a.beatsOn == true { _ = BeatCache.shared.beats(a.file) }
        let row = Dictionary(uniqueKeysWithValues: kinds.enumerated().map { ($1, $0) })
        var out: [Item] = []
        for k in p.captionTracks.indices {
            guard let r = row[.words(k)] else { continue }
            let off = p.captionTracks[k].isOff
            for q in p.captionTracks[k].cues { out.append(Item(id: q.id, row: r, start: q.start, end: q.end, kind: .words(k), thing: .words(q.text, off: off || q.disabled == true))) }
        }
        for (l, some) in pic.lanes {
            guard let r = row[.pic(l)] else { continue }
            for q in some {
                let thing: Thing = q.clip(A).map { .clip($0) } ?? { if case .layer(let o) = q { .layer(o) } else { .gap } }()
                out.append(Item(id: q.id, row: r, start: q.start, end: q.end, kind: .pic(l), thing: thing))
            }
        }
        // empty places: nothing to see, but they can be picked and closed
        let mixed = p.mixed
        for (c, start) in p.starts where c.isGap && !mixed { out.append(Item(id: c.id, row: row[.pic(1)]!, start: start, end: start + c.duration, kind: .pic(1), thing: .gap)) }
        for h in p.holes { let k = h.sound ? Kind.sound(h.lane) : .pic(h.lane); if let r = row[k] { out.append(Item(id: h.id, row: r, start: h.range.lowerBound, end: h.range.upperBound, kind: k, thing: .gap)) } }
        for a in p.audio { let k = Kind.sound(sounds[a.id] ?? 1); if let r = row[k] { out.append(Item(id: a.id, row: r, start: a.start, end: a.end, kind: k, thing: .sound(a))) } }
        items = out.sorted { ($0.row, $0.isGap ? 0 : 1, $0.start) < ($1.row, $1.isGap ? 0 : 1, $1.start) }
        joints = p.joints
        // a track more or less on top: V1 stays where it is on the screen
        let v1 = rows.first { $0.kind == .pic(1) }?.y
        stack()
        if let v1, let now = rows.first(where: { $0.kind == .pic(1) })?.y { oy += now - v1 }
        if let h = hover, item(h) == nil { hover = nil }
        if bounds.width > 200, !items.isEmpty {
            let part = length * px / Double(max(1, wide))
            if !fitted || (whole && (part > 1 || part < 0.45)) { if !fitted { toV1() }; fitted = true; fit() }
        }
        clampScroll()
        s.zoom.set(px)
        place()
    }

    /// The tracks from the top. Where there is room, some of it stays above the pictures for the next track.
    private func stack() {
        let pics = CGFloat(kinds.count { $0.isPic }), sounds = CGFloat(kinds.count { $0.isSound }), words = CGFloat(kinds.count) - pics - sounds
        let free = bounds.height - Self.ruler - 14 - Self.over - words * (24 + Self.between) - (pics + sounds) * Self.between, part = free / max(1, pics * 64 + sounds * 44)
        let h = (words: CGFloat(24), pic: min(64, max(48, (64 * part).rounded(.down))), sound: min(44, max(38, (44 * part).rounded(.down))))
        high = h
        func height(_ k: Kind) -> CGFloat { switch k { case .words: h.words; case .pic: h.pic; case .sound: h.sound } }
        let all = kinds.reduce(0) { $0 + height($1) + Self.between }, spare = bounds.height - Self.ruler - all - 14
        var y = Self.ruler + min(max(Self.over, spare / 2), h.pic + Self.between), last: Kind?
        rows = kinds.map { k in
            if let last, last.isPic != k.isPic { y += last.isPic ? 6 : 2 }   // pictures and sounds a little apart
            last = k
            defer { y += height(k) + Self.between }
            return Row(kind: k, y: y, h: height(k), locked: lockedRows.contains(k))
        }
    }
    private var topPic: Row { rows.first { $0.kind.isPic } ?? Row(kind: .pic(1), y: Self.ruler + 8, h: high.pic) }
    /// Where a track that isn't there yet would be.
    private func y(of lane: Int) -> CGFloat {
        if let r = rows.first(where: { $0.kind == .pic(lane) }) { return r.y - oy }
        return max(Self.ruler + 2, topPic.y - oy - CGFloat(lane - topPic.kind.lane) * (topPic.h + Self.between))
    }
    /// Its height: a new one only as much as there is room for, so it covers nothing.
    private func h(of lane: Int) -> CGFloat {
        rows.contains { $0.kind == .pic(lane) } ? high.pic : min(high.pic, max(14, topPic.y - oy - Self.between - y(of: lane)))
    }
    private func y(ofSound lane: Int) -> CGFloat {
        if let r = rows.first(where: { $0.kind == .sound(lane) }) { return r.y - oy }
        return (rows.last.map { $0.y + $0.h + Self.between } ?? Self.ruler) - oy
    }
    /// The picture track at a height: over the highest one it is a new one, under V1 it is V1.
    private func lane(at y: CGFloat) -> Int {
        if y < topPic.y - oy - 1 { return topPic.kind.lane + 1 }
        return rows.last { $0.kind.isPic && y >= $0.y - oy - Self.between / 2 }?.kind.lane ?? topPic.kind.lane
    }
    private func soundLane(at y: CGFloat) -> Int {
        let some = rows.filter(\.kind.isSound)
        if let l = some.last, y > l.y - oy + l.h + 2 { return l.kind.lane + 1 }
        return some.last { y >= $0.y - oy - Self.between / 2 }?.kind.lane ?? 1
    }

    /// More tracks than fit: V1 and the first sounds are in sight first.
    private func toV1() {
        guard tall > bounds.height, let v = rows.first(where: { $0.kind == .pic(1) }) else { return }
        oy = v.y + v.h + high.sound + 14 - bounds.height
    }

    /// Where a sound from a panel lands: over the pictures the first track that is free there.
    private func soundLane(at y: CGFloat, _ t: Double, _ long: Double) -> Int {
        rows.contains { $0.kind.isSound && y >= $0.y - oy - Self.between / 2 } ? soundLane(at: y) : p.freeSoundLane(t...(t + max(0.1, long)))
    }

    private var tall: CGFloat { (rows.last.map { $0.y + $0.h } ?? 0) + 14 }
    private func clampScroll() {
        ox = min(max(-Self.pad, ox), max(-Self.pad, CGFloat(length * px) - wide + 160))
        oy = min(max(0, oy), max(0, tall - bounds.height))
    }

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
            stack()
            // a lower window: V1 doesn't go out of sight
            if let v = rows.first(where: { $0.kind == .pic(1) }), v.y + v.h - oy > bounds.height { toV1() }
        }
        // (all of it was seen: in a window of another size it is again)
        if bounds.width > 200, !items.isEmpty, !fitted || whole && abs(bounds.width - laid) > 0.5 { if !fitted { toV1(); fitted = true }; fit() } else { clampScroll(); place() }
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
        // (while it plays none of them is the one that would be changed)
        for b in keyed { b.light(s.stage.playing ? nil : x(s.stage.time) - b.frame.minX, near: CGFloat(0.025 * px)) }
    }
    /// The boxes that show keyframes.
    private var keyed: [Box] = []
    /// Where the keyframes of a selected thing are, from its start.
    private func marks(_ i: Item, from: Double) -> [CGFloat] {
        guard s.picked.contains(i.id) else { return [] }
        switch i.thing {
        case .clip(let c) where !c.keyframes.isEmpty: break
        case .layer(let o) where !o.keys.isEmpty: break
        default: return []
        }
        return s.p.keyMarks(i.id).map { CGFloat(($0.at - from) * px) }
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
        for l in [bands, stuff, joins, top] { l.frame = board.bounds }
        heads.frame = CGRect(x: 0, y: 0, width: Self.head, height: bounds.height)
        heads.show(rows, oy)
        // the rows
        while bands.sublayers?.count ?? 0 < rows.count { let l = CALayer(); l.actions = Box.still; l.cornerRadius = 5; bands.addSublayer(l) }
        for (k, l) in (bands.sublayers ?? []).enumerated() {
            l.isHidden = k >= rows.count
            guard k < rows.count else { continue }
            l.frame = CGRect(x: -6, y: rows[k].y - oy, width: wide + 12, height: rows[k].h)
            l.backgroundColor = Ink.nsPanel.withAlphaComponent(rows[k].locked ? 0.25 : 0.6).cgColor
        }
        // what is on them
        var seen = Set<UUID>()
        keyed = []
        for (n, i) in items.enumerated() {
            let h = held[i.id]
            if h == nil || copying { box(i.id, i, i.start, i.end, nil, nil, CGFloat(n) / CGFloat(items.count + 1), false, scale, &seen) }
            if let h { box(copying ? .made(from: i.id.uuidString, "in the hand") : i.id, i, h.start, h.end, h.y, h.h, 2, true, scale, &seen) }
        }
        for (id, b) in boxes where !seen.contains(id) { b.removeFromSuperlayer(); boxes[id] = nil }
        drawJoins(scale)
        // the marked part
        marked.isHidden = s.range == nil
        if let r = s.range {
            marked.frame = CGRect(x: x(r.lowerBound), y: 0, width: CGFloat((r.upperBound - r.lowerBound) * px), height: bounds.height)
            marked.backgroundColor = Ink.nsPick.withAlphaComponent(0.13).cgColor
        }
        rulerLayer.frame = CGRect(x: 0, y: 0, width: wide, height: Self.ruler)
        rulerLayer.contentsScale = scale
        rulerLayer.show(ox: ox, px: px, back: Ink.nsPanel.cgColor, ink: Ink.nsFaint, line: Ink.nsLine.cgColor, frame: s.stage.frame, range: s.range, pick: Ink.nsPick.cgColor)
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
        // (a box keeps its look only as long as it is the same thing)
        let look: Box.What
        switch i.thing {
        case .gap: look = .gap
        case .words(let t, let off): look = .words(t, off: off)
        // moved along it shows the same part, an edge that is pulled shows more or less of it
        case .clip(let c): look = .clip(c, name: Files.name(c.mediaFile), head: lifted && b - a != i.end - i.start ? a - i.start : 0)
        case .layer(let o): look = .layer(o, cut: lifted && b - a != i.end - i.start ? a - i.start : 0)
        case .sound(let o): let along = lifted && abs((b - a) - (i.end - i.start)) < 1e-9; look = .sound(o, head: along ? 0 : a - i.start, moved: along, duck: s.p.autoMix?.duck(for: o.id))
        }
        seen.insert(key)
        let box = boxes[key] ?? { let n = Box(); boxes[key] = n; stuff.addSublayer(n); return n }()
        let f = CGRect(x: x0 + 0.5, y: y ?? r.y - oy, width: max(2, x1 - x0 - 1), height: high ?? r.h)
        box.contentsScale = scale
        if lifted, box.zPosition != z { stuff.addSublayer(box) }   // over all the others
        box.zPosition = z
        // (what can't be read is marked: its place in the video is black)
        let file: String? = switch i.thing { case .clip(let c): c.mediaFile; case .layer(let o): o.kind.mediaFile; case .sound(let a): a.file; default: nil }
        box.show(look, f, px: px, seen: -40...(wide + 40), picked: s.picked.contains(i.id), over: hover == i.id && !r.locked, bad: file.flatMap { Grants.shared.bad[$0] } != nil, scale: scale)
        // moved along they go with it, an edge that is pulled leaves them where they are
        let along = lifted && abs((b - a) - (i.end - i.start)) < 1e-9
        box.keys(marks(i, from: along ? i.start : a))
        if box.hasKeys { keyed.append(box) }
        if r.locked { box.opacity *= 0.6 }
        if lifted, copying { box.opacity *= 0.85 }
    }

    /// A small bow tie on every cut with a transition, as wide as the transition is long.
    private func drawJoins(_ scale: CGFloat) {
        joinSpots = []
        let one = drag == nil ? s.pickedCut : nil, piece = one.flatMap(item)
        cutLine.isHidden = piece == nil
        if let i = piece { cutLine.frame = CGRect(x: x(i.start) - 1.5, y: rows[i.row].y - oy - 2, width: 3, height: rows[i.row].h + 4) }
        if drag == nil {
            for j in joints {
                guard let cut = j.cut, let r = rows.first(where: { $0.kind == .pic(j.lane) }) else { continue }
                let w = max(18, CGFloat(cut.duration * px)), f = CGRect(x: x(j.time) - w / 2, y: r.y - oy + (r.h - 24) / 2 - 9, width: w, height: 18)
                if f.maxX > -20, f.minX < wide + 20 { joinSpots.append((j.id, f)) }
            }
        }
        while joins.sublayers?.count ?? 0 < joinSpots.count {
            let l = CALayer(), m = CAShapeLayer()
            for k in [l, m] { k.actions = Box.still }
            l.cornerRadius = 5
            m.path = { let p = CGMutablePath(); p.addLines(between: [.init(x: -6, y: -4.5), .init(x: 0, y: 0), .init(x: -6, y: 4.5)]); p.closeSubpath(); p.addLines(between: [.init(x: 6, y: -4.5), .init(x: 0, y: 0), .init(x: 6, y: 4.5)]); p.closeSubpath(); return p }()
            l.addSublayer(m)
            joins.addSublayer(l)
        }
        for (k, l) in (joins.sublayers ?? []).enumerated() {
            l.isHidden = k >= joinSpots.count
            guard k < joinSpots.count, let m = l.sublayers?.first as? CAShapeLayer else { continue }
            let (id, f) = joinSpots[k], on = s.pickedCut == id
            l.frame = f
            l.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
            l.borderWidth = 1
            l.borderColor = (on ? Ink.nsPick : NSColor.white.withAlphaComponent(0.35)).cgColor
            m.position = CGPoint(x: f.width / 2, y: 9)
            m.fillColor = NSColor.white.cgColor
        }
    }

    // MARK: Scrolling

    override func scrollWheel(with e: NSEvent) {
        let at = convert(SelfDrive.wheelAt ?? e.locationInWindow, from: nil).x - Self.head
        var dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        if !e.hasPreciseScrollingDeltas { dx *= 12; dy *= 12 }
        if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option) { zoom(to: px * pow(1.01, Double(dy)), about: at); return }
        // a mouse has only one wheel: when there is nothing to see below, it moves in time
        if abs(dy) > abs(dx) { if tall > bounds.height { oy -= dy } else { ox -= dy } } else { ox -= dx }
        clampScroll()
        place()
    }
    override func magnify(with e: NSEvent) { zoom(to: px * (1 + Double(e.magnification)), about: convert(e.locationInWindow, from: nil).x - Self.head) }

    // MARK: Under the mouse

    enum Spot: Equatable {
        case nothing, ruler, locked(String)
        case item(UUID)
        case edge(UUID, leading: Bool)
        case roll(UUID, UUID)
        case fade(UUID, leading: Bool)
        case mark(start: Bool)
    }
    private var hover: UUID?

    func item(_ id: UUID) -> Item? { items.first { $0.id == id } }

    func spot(_ at: CGPoint) -> Spot {
        let q = CGPoint(x: at.x - Self.head, y: at.y)
        if q.y < Self.ruler {
            if let r = s.range { if abs(q.x - x(r.lowerBound)) < 6 { return .mark(start: true) }; if abs(q.x - x(r.upperBound)) < 6 { return .mark(start: false) } }
            return .ruler
        }
        guard let r = rows.indices.first(where: { q.y >= rows[$0].y - oy && q.y < rows[$0].y - oy + rows[$0].h }) else { return .nothing }
        let all = items.filter { $0.row == r }, here = all.filter { !$0.isGap }
        if rows[r].locked { return here.contains { q.x >= x($0.start) && q.x <= x($0.end) } ? .locked(rows[r].kind.name ?? "") : .nothing }
        if let j = joinSpots.first(where: { abs($0.frame.midX - q.x) < 9 && $0.frame.contains(CGPoint(x: q.x, y: q.y)) }), let k = here.firstIndex(where: { $0.id == j.id }), k > 0 { return .roll(here[k - 1].id, j.id) }
        let e = Self.edge
        // a cut: the end of one, the middle, the start of the other
        if rows[r].kind.isPic {
            for (a, b) in zip(here, here.dropFirst()) where b.start <= a.end + Project.gapMin && abs(q.x - x(b.start)) < e + 2 {
                let d = q.x - x(b.start), room = min(CGFloat((a.end - a.start) * px), CGFloat((b.end - b.start) * px))
                if room < 24 { break }
                return abs(d) <= 3 ? .roll(a.id, b.id) : d < 0 ? .edge(a.id, leading: false) : .edge(b.id, leading: true)
            }
        }
        guard let i = here.last(where: { q.x >= x($0.start) - 3 && q.x <= x($0.end) + 3 }) else {
            return all.last { $0.isGap && q.x >= x($0.start) && q.x <= x($0.end) }.map { .item($0.id) } ?? .nothing
        }
        let w = x(i.end) - x(i.start), reach = min(e, w / 4)
        if case .sound(let a) = i.thing, q.y < rows[r].y - oy + 12, w > 40 {
            if abs(q.x - (x(i.start) + CGFloat(a.fades.in * px) + 6)) < 8 { return .fade(i.id, leading: true) }
            if abs(q.x - (x(i.end) - CGFloat(a.fades.out * px) - 6)) < 8 { return .fade(i.id, leading: false) }
        }
        if q.x < x(i.start) + reach { return .edge(i.id, leading: true) }
        if q.x > x(i.end) - reach { return .edge(i.id, leading: false) }
        return .item(i.id)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func cursorUpdate(with e: NSEvent) { point(e) }
    override func mouseMoved(with e: NSEvent) { point(e) }
    override func mouseExited(with e: NSEvent) { NSCursor.arrow.set(); setHover(nil) }
    private func setHover(_ id: UUID?) { if hover != id { hover = id; place() } }
    private func point(_ e: NSEvent) {
        guard drag == nil else { return }
        let sp = spot(convert(e.locationInWindow, from: nil))
        cursor(sp).set()
        switch sp { case .item(let id), .edge(let id, _), .fade(let id, _): setHover(id); case .roll(let a, _): setHover(a); default: setHover(nil) }
    }
    func cursor(_ sp: Spot) -> NSCursor {
        switch sp {
        case .edge(_, let l): l ? .resizeRight : .resizeLeft
        case .roll, .mark: .resizeLeftRight
        case .fade: .pointingHand
        case .locked: .operationNotAllowed
        default: .arrow
        }
    }

    // MARK: Snapping

    /// Where things catch: cuts, edges of everything, the playhead, the marks, the start.
    private func catches(but: Set<UUID>) -> [Double] {
        var c = [0, s.stage.time]
        for i in items where !but.contains(i.id) && !i.isGap { c.append(i.start); c.append(i.end) }
        if let r = s.range { c += [r.lowerBound, r.upperBound] }
        for a in p.audio where a.beatsOn == true { c += a.timelineBeats }
        return c
    }
    /// `ends`: the times that can catch. Gives back how much to add so the nearest one sits exactly.
    private func snap(_ ends: [Double], _ to: [Double]) -> (Double, Double)? {
        guard s.snapping, !flags.contains(.command) else { return nil }
        var best: (Double, Double)?
        for e in ends { for c in to where abs(c - e) * px < 8 && abs(c - e) < abs(best?.0 ?? .infinity) { best = (c - e, c) } }
        return best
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
    }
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
    private var catching: [Double] = []
    private var landing = Landing()

    override func mouseDown(with e: NSEvent) {
        (window as? MainWindow)?.endTyping()
        window?.makeFirstResponder(self)
        let at = convert(e.locationInWindow, from: nil)
        last = at
        flags = e.modifierFlags
        let sp = spot(at), add = flags.contains(.shift) || flags.contains(.command)
        s.shelfPick = []
        switch sp {
        case .ruler:
            s.stage.pause()
            drag = .scrub
            scrub(at)
        case .mark(let start): drag = .mark(start: start)
        case .nothing, .locked:
            if case .locked(let n) = sp { say(L("\(n) is locked", "\(n) je zamčená"), at) }
            if !add { s.picked = [] }
            s.stage.pause()
            s.stage.seek(max(0, time(at.x - Self.head)))
            drag = .lasso(at, add ? s.picked : [])
        case .item(let id):
            if e.clickCount == 2, item(id)?.isGap != true { s.openItem(id); return }
            if add { if s.picked.contains(id) { s.picked.remove(id) } else { s.picked.insert(id) } } else if !s.picked.contains(id) { s.picked = [id] }
            drag = .press(id, at, add: add)
        case .edge(let id, let l):
            guard let i = item(id) else { return }
            if !s.picked.contains(id) { s.picked = [id] }
            s.stage.pause()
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
        }
    }

    override func mouseDragged(with e: NSEvent) {
        let at = convert(e.locationInWindow, from: nil)
        last = at
        flags = e.modifierFlags
        go(at)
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
            guard hypot(at.x - from.x, at.y - from.y) > 4, let grab = item(id), !grab.isGap else { return }
            if !s.picked.contains(id) { s.picked.insert(id) }
            // everything selected goes along, an empty place and a locked track don't
            let some = items.filter { s.picked.contains($0.id) && !$0.isGap && !rows[$0.row].locked }
            guard !some.isEmpty else { return }
            s.stage.pause()
            let ids = Set(some.map(\.id))
            // their own places hold them too, so a clip goes straight up without slipping aside
            catching = catches(but: ids)
            drag = .move(Moving(items: some, grab: grab, from: CGPoint(x: from.x + ox, y: from.y + oy), ids: ids, start: some.map(\.start).min()!, end: some.map(\.end).max()!, pics: some.allSatisfy(\.kind.isPic)))
            NSCursor.closedHand.set()
            go(at)
        case .move(let m): move(m, at)
        case .edge(let i, let l, let from): trim(i, l, Double(at.x - from) / px)
        case .roll(let a, let b, let from):
            var d = Double(at.x - from) / px
            if let c = snap([b.start + d], catching) { d += c.0; showSnap(c.1) } else { showSnap(nil) }
            d = p.cutRange(a.id, b.id).clamp(s.stage.grid(b.start + d) - b.start)
            held = [a.id: Held(start: a.start, end: a.end + d), b.id: Held(start: b.start + d, end: b.end)]
            amount = d
            place()
            peek(a, b, by: d)
            say("\(frames(d))", at)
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
                !i.isGap && !rows[i.row].locked && CGRect(x: x(i.start) + Self.head, y: rows[i.row].y - oy, width: CGFloat((i.end - i.start) * px), height: rows[i.row].h).intersects(r)
            }.map(\.id))
        case nil: break
        }
    }

    /// Near the edge of the window the timeline goes on by itself, along and to the tracks that aren't in sight.
    private var puller: Timer?
    private var pulling: CGPoint {
        let x = last.x - Self.head
        var v = CGPoint(x: x > wide - 20 ? min(18, (x - wide + 20) / 4) : x < 12 && ox > -Self.pad ? max(-18, (x - 12) / 4) : 0, y: 0)
        if case .move = drag {
            if last.y < Self.ruler + 14, oy > 0 { v.y = -5 } else if last.y > bounds.height - 14, oy < tall - bounds.height { v.y = 5 }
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
                self.oy = min(max(0, self.oy + v.y), max(0, self.tall - self.bounds.height))
                self.place()
                self.go(self.last)
                self.pull()
            }
        }
    }

    private func scrub(_ at: CGPoint) {
        var t = max(0, time(at.x - Self.head))
        if let c = snap([t], items.filter { $0.kind.isPic && !$0.isGap }.flatMap { [$0.start, $0.end] }) { t = c.1 } else { t = s.stage.grid(t) }
        s.stage.seek(t)
    }

    private var amount = 0.0

    /// Things in the hand: along the timeline and to any other track of their kind. With Option copies go and the
    /// originals stay. They lie down over what is there; with gaps closed they go between the others.
    private func move(_ m: Moving, _ at: CGPoint) {
        copying = flags.contains(.option)
        var to = Landing(), note: String?
        // the track under the mouse
        if case .pic(let from) = m.grab.kind {
            let low = m.items.compactMap { if case .pic(let l) = $0.kind { l } else { nil } }.min() ?? from
            // alone on the highest track it can't go higher: there would only be an empty track under it
            let most = !copying && from > 1 && topPic.kind == .pic(from) && !items.contains { $0.row == m.grab.row && !$0.isGap && !m.ids.contains($0.id) } ? from : topPic.kind.lane + 1
            to.up = max(min(lane(at: at.y), most) - from, 1 - low)
            if let l = Set(m.items.compactMap { if case .pic(let l) = $0.kind { l + to.up } else { nil } }).first(where: { p.lockedLane($0) }) { note = L("\(Project.name(l)) is locked", "\(Project.name(l)) je zamčená"); to.up = 0 }
            to.lane = from + to.up
        } else if case .sound(let from) = m.grab.kind {
            let low = m.items.compactMap { if case .sound(let l) = $0.kind { l } else { nil } }.min() ?? from
            let bottom = rows.last?.kind.lane ?? 1, alone = !copying && bottom == from && !items.contains { $0.row == m.grab.row && !m.ids.contains($0.id) }
            to.down = max(min(soundLane(at: at.y), alone ? from : bottom + 1) - from, 1 - low)
            if let l = Set(m.items.compactMap { if case .sound(let l) = $0.kind { l + to.down } else { nil } }).first(where: { p.lockedLane($0, sound: true) }) { note = L("\(Project.name(l, sound: true)) is locked", "\(Project.name(l, sound: true)) je zamčená"); to.down = 0 }
        }
        // held over a locked track nothing moves
        let raw = note == nil ? max(Double(at.x + ox - m.from.x) / px, -m.start) : 0
        to.by = raw
        let away = to.up != 0 || to.down != 0
        let ends = m.items.count > 1 ? [m.start, m.end, m.grab.start, m.grab.end] : [m.start, m.end]
        if note != nil { showSnap(nil) } else if let c = snap(ends.map { $0 + raw }, catching + (away || copying ? ends : [])) { to.by += c.0; showSnap(c.1) } else { showSnap(nil); to.by = s.stage.grid(m.start + raw) - m.start }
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
            case .sound(let l): h.y = y(ofSound: l + to.down); h.h = high.sound
            case .words: if copying { h.y = rows[i.row].y - oy }
            }
            if to.between != nil { h.y = (h.y ?? 0) - 5 }
            held[i.id] = h
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropLine.isHidden = line == nil
        dropLine.opacity = 1
        if let line {
            dropLine.frame = CGRect(x: x(line.x) - 1.5, y: y(of: line.lane) - 4, width: 3, height: high.pic + 8)
            dropLine.cornerRadius = 1.5
        }
        // a track that isn't there yet
        let new = to.up != 0 && !rows.contains { $0.kind == .pic(to.lane) } ? y(of: to.lane) : to.down != 0 && !rows.contains { $0.kind == .sound(m.grab.kind.lane + to.down) } ? y(ofSound: m.grab.kind.lane + to.down) : nil
        fresh.isHidden = new == nil
        if let new { fresh.frame = CGRect(x: -6, y: new, width: wide + 12, height: m.grab.kind.isPic ? h(of: to.lane) : high.sound) }
        CATransaction.commit()
        place()
        let track = m.grab.kind.isPic ? Project.name(to.lane) : m.grab.kind.isSound ? Project.name(m.grab.kind.lane + to.down, sound: true) : nil
        let where_ = [new != nil ? track.map { L("new track \($0)", "nová stopa \($0)") } : away ? track : nil, to.between == nil && abs(to.by) > 0.0005 ? frames(to.by) : nil, copying ? L("copy", "kopie") : nil].compactMap { $0 }
        if let t = note ?? (where_.isEmpty ? nil : where_.joined(separator: ", ")) { say(t, at) } else { bubble.isHidden = true }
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

    private func trim(_ i: Item, _ l: Bool, _ by: Double) {
        var d = by
        let e = l ? i.start : i.end
        if let c = snap([e + d], catching) { d += c.0; showSnap(c.1) } else { showSnap(nil); d = s.stage.grid(e + d) - e }
        let len = i.end - i.start
        var r: ClosedRange<Double> = 0.1...36000, most = false
        switch i.thing {
        case .clip(let c): r = c.trimLengthRange(leading: l); most = true
        case .layer(let o): r = Piece.layer(o).lengths(leading: l, p.canvas.aspect); most = o.kind.isVideo
        case .sound(let a): r = 0.1...max(0.1, l ? len + a.inPoint / max(0.01, a.speed) : (a.sourceDuration - a.inPoint) / max(0.01, a.speed)); most = true
        case .words:
            let q = p.captionTracks[i.kind.lane].cues, n = q.firstIndex { $0.id == i.id } ?? 0
            r = 0.1...max(0.1, l ? i.end - (n > 0 ? q[n - 1].end : 0) : (n + 1 < q.count ? q[n + 1].start : 36000) - i.start)
        case .gap: break
        }
        // nothing starts before the video does (with gaps closed the rest of the track makes room instead)
        if l, !(i.kind.isPic && s.closeGaps) { r = min(r.lowerBound, i.end)...max(min(r.lowerBound, i.end), min(r.upperBound, i.end)) }
        let want = l ? len - d : len + d, now = r.clamp(want)
        d = l ? len - now : now - len
        amount = now
        held = [i.id: l ? Held(start: i.start + d, end: i.end) : Held(start: i.start, end: i.end + d)]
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
            guard was[i.id] != nil, abs(amount - (i.end - i.start)) > 0.0005 else { break }
            let now = amount, id = i.id
            switch i.kind {
            case .pic:
                s.arrange(L("Trim", "Zkrátit")) { $0.pull(id, leading: l, toLength: now, close: closing) }
            case .sound: s.arrange(L("Trim the sound", "Zkrátit zvuk")) { $0.pullSound(id, leading: l, toLength: now) }
            case .words: s.change(L("Caption timing", "Časování titulku"), settled: true) { q in q.cue(id) { c in if l { c.start = c.end - now } else { c.end = c.start + now } } }
            }
        case .roll(let a, let b, _):
            guard moved, abs(amount) > 0.0005 else { break }
            let by = amount
            s.arrange(L("Move the cut", "Posunout střih")) { $0.moveCut(a.id, b.id, by: by) }
        case .move(let m):
            guard moved else { break }
            if let k = to.between { s.tuck(m.ids, after: k.after, before: k.before, on: to.lane, up: to.up, copy: copy) }
            else if abs(to.by) > 0.0005 || to.up != 0 || to.down != 0 { s.carry(m.ids, by: to.by, up: to.up, down: to.down, copy: copy) }
        case .fade: s.keepPreview(L("Fade", "Náběh a doběh"), settled: true)
        default: break
        }
        if case .move = d, rows.count > 0 { stack() }
        place()
        // what is under the mouse now is known when it moves again
        NSCursor.arrow.set()
        setHover(nil)
    }
    private func letGo() {
        drag = nil
        puller?.invalidate(); puller = nil
        showSnap(nil)
        for l in [lasso, dropLine, fresh] { l.isHidden = true }
        bubble.isHidden = true
        (held, copying, landing) = ([:], false, Landing())
        s.peek = nil
    }
    /// Esc with something in the hand: it goes back where it was.
    func putBack() -> Bool {
        switch drag {
        case .move, .edge, .roll: break
        case .fade: s.dropPreview()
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
    private func peek(_ a: Item, _ b: Item, by d: Double) {
        guard a.clip != nil || b.clip != nil else { return }
        let fr = s.stage.frame
        s.show(Peek(left: side(a.clip, { $0.trimmed(toLength: $0.duration + d, leading: false).outPoint - fr * $0.speed }, true), right: side(b.clip, { $0.trimmed(toLength: $0.duration - d, leading: true).inPoint }, true)))
    }

    // MARK: The right button

    override func menu(for e: NSEvent) -> NSMenu? {
        let at = convert(e.locationInWindow, from: nil), sp = spot(at)
        var id: UUID?
        switch sp { case .item(let i), .edge(let i, _), .fade(let i, _): id = i; case .roll(let a, _): id = a; default: break }
        if let id, !s.picked.contains(id) { s.picked = [id] }
        return s.menu(for: id, at: time(at.x - Self.head))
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
        if let (kind, _) = i.draggingPasteboard.string(forType: .string).flatMap(PanelDrag.read) {
            setHover(nil)
            switch kind {
            case .sound:
                let l = soundLane(at: at.y, landingFree(at), 1), r = rows.last { $0.kind.isSound }
                guard !p.lockedLane(l, sound: true) else { dropLine.isHidden = true; return [] }
                dropLine.frame = CGRect(x: x(landingFree(at)) - 1.5, y: y(ofSound: l) - 3, width: 3, height: high.sound + 6)
                if l > r?.kind.lane ?? 1 { show(new: y(ofSound: l), high.sound) }
            case .cut:
                guard let j = s.joint(near: time(at.x - Self.head), on: lane(at: at.y)) else { dropLine.isHidden = true; return [] }
                dropLine.frame = CGRect(x: x(j.time) - 1.5, y: y(of: j.lane) - 4, width: 3, height: high.pic + 8)
            case .look, .effect:
                dropLine.isHidden = true
                guard let id = under(at) else { return [] }
                setHover(id)
            }
            return .copy
        }
        let to = drop(at), (pics, sounds) = carried(i.draggingPasteboard)
        guard pics == 0 && sounds > 0 || !p.lockedLane(to.lane) else { dropLine.isHidden = true; return [] }
        if pics == 0, sounds > 0 {
            let l = soundLane(at: at.y, to.t, sounds)
            guard !p.lockedLane(l, sound: true) else { dropLine.isHidden = true; return [] }
            dropLine.frame = CGRect(x: x(to.t), y: y(ofSound: l), width: max(6, CGFloat(sounds * px)), height: high.sound)
            (dropLine.cornerRadius, dropLine.opacity) = (5, 0.45)
            if !rows.contains(where: { $0.kind == .sound(l) }) { show(new: y(ofSound: l), high.sound) }
            return .copy
        }
        if to.insert { dropLine.frame = CGRect(x: x(to.t) - 1.5, y: y(of: to.lane) - 4, width: 3, height: high.pic + 8) } else {
            // as long as it will be
            dropLine.frame = CGRect(x: x(to.t), y: y(of: to.lane), width: max(6, CGFloat((pics > 0 ? pics : 90 / px) * px)), height: h(of: to.lane))
            (dropLine.cornerRadius, dropLine.opacity) = (5, 0.45)
        }
        if !rows.contains(where: { $0.kind == .pic(to.lane) }) { show(new: y(of: to.lane), h(of: to.lane)) }
        return .copy
    }
    private func show(new y: CGFloat, _ h: CGFloat) { fresh.isHidden = false; fresh.frame = CGRect(x: -6, y: y, width: wide + 12, height: h) }
    /// How long the footage from the panel is, pictures and sounds. (Files from the Finder nobody has opened yet.)
    private func carried(_ b: NSPasteboard) -> (Double, Double) {
        guard let text = b.string(forType: .string), text.hasPrefix(ShelfDrag.mark) else { return (0, 0) }
        let some = ShelfDrag.files(text).compactMap { f in s.shots.first { $0.file == f } }
        return (some.filter { $0.kind != .sound }.reduce(0) { $0 + $1.made().duration }, some.filter { $0.kind == .sound }.reduce(0) { $0 + ($1.to ?? $1.length) - ($1.from ?? 0) })
    }
    private func doneDropping() { for l in [dropLine, fresh] { l.isHidden = true }; dropLine.opacity = 1; setHover(nil) }
    override func draggingExited(_ i: NSDraggingInfo?) { doneDropping() }
    override func draggingEnded(_ i: NSDraggingInfo) { doneDropping() }

    /// The clip or the picture under the mouse, on any track.
    private func under(_ at: CGPoint) -> UUID? {
        let q = CGPoint(x: at.x - Self.head, y: at.y)
        guard let i = items.last(where: { !$0.isGap && !rows[$0.row].locked && q.x >= x($0.start) && q.x <= x($0.end) && q.y >= rows[$0.row].y - oy && q.y < rows[$0.row].y - oy + rows[$0.row].h }) else { return nil }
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
            case .sound: if let m = SoundLibrary.shared.items.first(where: { $0.id == id }) { s.add(m, at: landingFree(at), lane: rows.contains { $0.kind.isSound && at.y >= $0.y - oy - Self.between / 2 } ? soundLane(at: at.y) : nil) }
            case .cut: s.transition(CutTransition(key: id), at: s.joint(near: time(at.x - Self.head), on: lane(at: at.y))?.id)
            case .look: if let u = under(at) { s.look(id == "none" ? nil : id, on: [u]) }
            case .effect: if let u = under(at), let k = FXKind(rawValue: id) { s.effect(k, on: [u]) }
            }
            return true
        }
        let to = drop(at), sound = at.y > topPic.y - oy && rows.contains { $0.kind.isSound && at.y >= $0.y - oy } ? soundLane(at: at.y) : nil
        if let text = b.string(forType: .string), text.hasPrefix(ShelfDrag.mark) {
            s.put(ShelfDrag.files(text).compactMap { f in s.shots.first { $0.file == f } }, at: to.t, how: .track(to.lane, insert: to.insert), sound: sound)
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
        /// `duck`: where it goes down under someone's words.
        case sound(AudioItem, head: Double, moved: Bool, duck: AutoMixDuck?)
    }
    static let still: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "sublayers": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(),
                                            "borderColor": NSNull(), "borderWidth": NSNull(), "opacity": NSNull(), "frame": NSNull(), "path": NSNull(), "zPosition": NSNull(), "string": NSNull(), "foregroundColor": NSNull()]
    private let tiles = CALayer(), wave = CAShapeLayer(), fade = CAShapeLayer(), beats = CAShapeLayer(), plate = CALayer(), label = CATextLayer(), ring = CALayer(), grip = CALayer(), grip2 = CALayer()
    /// Diamonds of the keyframes at the bottom, the one under the playhead in the color of what is selected.
    private let diamonds = CAShapeLayer(), lit = CAShapeLayer()
    private var spots: [CGFloat] = []
    /// The sound under the pictures of a clip.
    static let wave: CGFloat = 20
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
        for g in [grip, grip2] { g.cornerRadius = 4; g.zPosition = 6; g.bounds.size = CGSize(width: 8, height: 8) }
        for (l, color) in [(diamonds, NSColor.white), (lit, NSColor(srgbRed: 0.894, green: 1, blue: 0.353, alpha: 1))] {
            l.actions = Self.still
            l.zPosition = 7
            l.fillColor = color.cgColor
            l.strokeColor = NSColor.black.withAlphaComponent(0.75).cgColor
            l.lineWidth = 1
            l.isHidden = true
            addSublayer(l)
        }
    }

    var hasKeys: Bool { !spots.isEmpty }
    func keys(_ x: [CGFloat]) {
        spots = x.filter { $0 > -1 && $0 < bounds.width + 1 }
        light(nil, near: 0)
    }
    func light(_ x: CGFloat?, near: CGFloat) {
        let here = spots.filter { s in x.map { abs(s - $0) < near } ?? false }
        for (l, some) in [(diamonds, spots.filter { !here.contains($0) }), (lit, here)] {
            l.isHidden = some.isEmpty
            guard !some.isEmpty else { continue }
            let p = CGMutablePath(), y = bounds.height - 8, d: CGFloat = 4.5
            for s in some {
                // (one at the very edge stays whole)
                let c = min(max(s, d + 2), max(d + 2, bounds.width - d - 2))
                p.addLines(between: [CGPoint(x: c, y: y - d), CGPoint(x: c + d, y: y), CGPoint(x: c, y: y + d), CGPoint(x: c - d, y: y)])
                p.closeSubpath()
            }
            l.path = p
        }
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func forget() { waveKey = ""; textKey = "" }

    @MainActor
    func show(_ w: What, _ f: CGRect, px: Double, seen: ClosedRange<CGFloat>, picked: Bool, over: Bool, bad: Bool, scale: CGFloat) {
        frame = f
        ring.frame = bounds
        ring.borderWidth = picked ? 2 : over ? 1 : 0
        ring.borderColor = (picked ? Ink.nsPick : Ink.nsText.withAlphaComponent(0.4)).cgColor
        let from = max(0, seen.lowerBound - f.minX), to = min(f.width, seen.upperBound - f.minX)
        var text = "", dark = true, line: CGFloat = 0
        opacity = 1
        grip.isHidden = true; grip2.isHidden = true; fade.isHidden = true; beats.isHidden = true
        switch w {
        case .gap:
            // nothing is there, it only shows that it can be picked
            backgroundColor = picked ? Ink.nsPick.withAlphaComponent(0.12).cgColor : NSColor.clear.cgColor
            hide()
            return
        case .clip(let c, let name, let head):
            backgroundColor = Ink.nsClip.cgColor
            opacity = c.isOff ? 0.35 : 1
            let high = Self.wave, film = c.still ? f.height : f.height - high, rt = c.retime
            tile(c.mediaFile, CGRect(x: 0, y: 0, width: f.width, height: film), c.aspect ?? 1.78, from...max(from, to)) { x in rt.source(atLocal: max(0, Double(x) / px + head)) }
            if c.still { wave.isHidden = true; waveKey = "" }
            else { draw(c.mediaFile, CGRect(x: 0, y: film, width: f.width, height: high), from, to, "\(c.id)\(c.inPoint)\(c.speed)\(head)", gain: c.volume, color: Ink.nsWave.cgColor, px) { rt.source(atLocal: $0 + head) } }
            text = name + ((c.hasCurve ? c.isSpeedChanged ? L("curve", "křivka") : nil : c.speedLabel).map { "  \($0)" } ?? "") + (c.fxs.isEmpty && c.filter == nil ? "" : "  fx")
        case .layer(let o, let cut):
            opacity = o.isOff ? 0.35 : 1
            if let file = o.kind.mediaFile {
                backgroundColor = Ink.nsClip.cgColor
                tile(file, bounds, o.aspect ?? 1.78, from...max(from, to)) { x in o.sourceTime(at: o.start + max(0, Double(x) / px + cut)) }
                text = Files.name(file)
            } else {
                tiles.isHidden = true
                // (as on the iPhone: a text violet, a drawing blue as pictures, an adjustment layer grey with stripes)
                backgroundColor = (o.isAdjustment ? Ink.nsStripes : o.kind.isSticker ? Ink.nsClip : Ink.nsLayer).cgColor
                text = o.isAdjustment ? Tool.layer.name : (o.kind.isSticker ? loc(o.title) : o.title).replacingOccurrences(of: "\n", with: " ")
                dark = Self.dark
            }
            wave.isHidden = true
            line = 0
        case .words(let t, let off):
            tiles.isHidden = true; wave.isHidden = true
            backgroundColor = Ink.nsWords.cgColor
            opacity = off ? 0.35 : 1
            text = t.replacingOccurrences(of: "\n", with: " ")
            dark = Self.dark
            line = 4
        case .sound(let a, let head, let moved, let duck):
            tiles.isHidden = true
            backgroundColor = Ink.nsSound.cgColor
            opacity = a.isOff ? 0.35 : 1
            let h = moved ? 0 : head
            draw(a.file, bounds.insetBy(dx: 0, dy: 3), from, to, "\(a.id)\(a.inPoint)\(a.speed)\(h)\(moved ? 0 : duck?.hashValue ?? 0)", gain: a.volume, color: Ink.nsSoundWave.cgColor, px,
                 quieter: moved ? nil : duck.map { d in let low = pow(10, -abs(d.depthDB) / 20), t0 = a.start + h; return { x in let t = t0 + x; return d.spans.contains { t > $0.start - 0.1 && t < $0.end + 0.3 } ? low : 1 } }) { a.inPoint + ($0 + h) * a.speed }
            text = a.name
            dark = Self.dark
            if a.beatsOn == true {
                let p = CGMutablePath(), by = moved ? 0 : a.start + head
                for t in moved ? [] : a.timelineBeats { let bx = CGFloat((t - by) * px); if bx >= from - 1, bx <= to + 1 { p.addRect(CGRect(x: bx - 0.5, y: f.height - 9, width: 1.5, height: 9)) } }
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
            if (picked || over) && f.width > 40 {
                grip.isHidden = false; grip2.isHidden = false
                for g in [grip, grip2] { g.backgroundColor = NSColor.white.cgColor }
                grip.position = CGPoint(x: min(f.width - 6, i + 6), y: 6)
                grip2.position = CGPoint(x: max(6, f.width - o - 6), y: 6)
            }
        }
        // its file can't be read: orange around it and under its name, the pictures from before go dark
        borderWidth = bad ? 1.5 : 0
        borderColor = Ink.nsWarn.cgColor
        tiles.opacity = bad ? 0.35 : 1
        if bad { text = "⚠︎ " + text; dark = false }
        plate.backgroundColor = (bad ? Ink.nsWarn : NSColor.black.withAlphaComponent(0.5)).cgColor
        // the name stays in sight while a long clip goes past the edge
        let lx = max(7, 7 - f.minX), lw = f.width - lx - 6
        label.isHidden = lw < (line == 4 ? 9 : 18)
        label.frame = CGRect(x: lx, y: line == 0 ? 4 : line, width: max(0, lw), height: 16)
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
        let film = bad || { if case .clip = w { return true }; if case .layer(let o, _) = w { return o.kind.mediaFile != nil }; return false }()
        plate.isHidden = !film || label.isHidden || text.isEmpty
        if film { plate.frame = CGRect(x: lx - 4, y: label.frame.minY - 1, width: min(textWidth, label.frame.width) + 8, height: 16) }
    }

    private static var dark: Bool { NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private func hide() { tiles.isHidden = true; wave.isHidden = true; label.isHidden = true; plate.isHidden = true }

    @MainActor
    private func tile(_ file: String, _ r: CGRect, _ aspect: Double, _ seen: ClosedRange<CGFloat>, _ time: (CGFloat) -> Double) {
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
            l.contents = ThumbnailCache.shared.image(file: file, at: time(min(x + w / 2, r.width)))
        }
    }

    @MainActor
    private func draw(_ file: String, _ r: CGRect, _ from: CGFloat, _ to: CGFloat, _ id: String, gain: Double, color: CGColor, _ px: Double, quieter: ((Double) -> Double)? = nil, _ time: (Double) -> Double) {
        guard let peaks = WaveformCache.shared.peaks(file), !peaks.isEmpty, to > from else { wave.isHidden = true; waveKey = ""; return }
        wave.isHidden = false
        wave.frame = r
        wave.fillColor = color
        // a little more than is seen, so scrolling doesn't draw it every time
        let step: CGFloat = 3, a = (max(0, from - 300) / 600).rounded(.down) * 600, b = min(r.width, ((to + 300) / 600).rounded(.up) * 600)
        let key = "\(id)|\(px)|\(a)|\(b)|\(r.width)|\(gain)|\(peaks.count)"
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

/// The heads of the tracks: V1, A1 and their switches. Hidden, silent, only this one, locked.
final class TrackHeads: NSView, NSViewToolTipOwner {
    let s: Session
    private var rows: [TimelineView.Row] = [], oy: CGFloat = 0, over: (Int, Int)?
    private var spots: [Spot] = [], tips: [NSView.ToolTipTag: String] = [:], heard: [Element] = []
    init(_ s: Session) { self.s = s; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    enum Button: Equatable { case words(Int), track(Project.Switch) }
    struct Spot { var row: Int, frame: CGRect, button: Button, on: Bool, name: String }

    func show(_ r: [TimelineView.Row], _ y: CGFloat) {
        rows = r; oy = y
        let new = made()
        if new.map(\.frame) != spots.map(\.frame) || new.map(\.name) != spots.map(\.name) {
            removeAllToolTips()
            // (AppKit doesn't hold on to who answers for a tool tip: a text given here would be gone before it is read)
            tips = Dictionary(new.map { (addToolTip($0.frame, owner: self, userData: nil), $0.name) }) { $1 }
        }
        spots = new
        needsDisplay = true
    }

    func view(_ v: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { tips[tag] ?? "" }

    private func made() -> [Spot] {
        rows.enumerated().flatMap { n, r -> [Spot] in
            let y = r.y - oy
            switch r.kind {
            case .words(let k):
                let off = s.p.captionTracks.indices.contains(k) && s.p.captionTracks[k].isOff
                return [Spot(row: n, frame: CGRect(x: 66, y: y + r.h / 2 - 9, width: 20, height: 18), button: .words(k), on: off, name: off ? L("Show captions", "Ukázat titulky") : L("Hide captions", "Skrýt titulky"))]
            case .pic, .sound:
                let t = r.kind.name!, pic = r.kind.isPic
                let all: [Project.Switch] = pic ? [.hidden, .silent, .alone, .locked] : [.silent, .alone, .locked]
                return all.enumerated().map { k, w in
                    let on = s.p.isOn(w, t)
                    let name = switch w {
                    case .hidden: on ? L("Show \(t)", "Ukázat \(t)") : L("Hide \(t)", "Skrýt \(t)")
                    case .silent: on ? L("Sound of \(t) on", "Zapnout zvuk \(t)") : L("Mute \(t)", "Ztlumit \(t)")
                    case .alone: on ? L("Play everything again", "Hrát zase všechno") : L("Play only \(t)", "Hrát jen \(t)")
                    case .locked: on ? L("Unlock \(t)", "Odemknout \(t)") : L("Lock \(t): nothing on it moves", "Zamknout \(t): nic se na ní nepohne")
                    }
                    return Spot(row: n, frame: CGRect(x: 7 + CGFloat(k) * 20, y: y + (r.h - 38) / 2 + 20, width: 19, height: 18), button: .track(w), on: on, name: name)
                }
            }
        }
    }

    override func draw(_ dirty: NSRect) {
        Ink.nsBack.setFill()
        bounds.fill()
        for (n, r) in rows.enumerated() {
            let y = r.y - oy
            Ink.nsPanel.withAlphaComponent(r.locked ? 0.4 : 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: 4, y: y, width: bounds.width - 5, height: r.h), xRadius: 5, yRadius: 5).fill()
            let name = r.kind.name ?? L("Captions", "Titulky") + (r.kind.lane == 0 ? "" : " \(r.kind.lane + 1)")
            let off = spots.contains { $0.row == n && $0.on && $0.button != .track(.alone) && $0.button != .track(.locked) }
            let words = r.kind.name == nil, high: CGFloat = words ? y + r.h / 2 - 7 : y + (r.h - 38) / 2 + 2
            let font = NSFont.systemFont(ofSize: words ? 11 : 12, weight: words ? .medium : .bold), plain: NSColor = words ? Ink.nsSoft : Ink.nsText
            let color: NSColor = off ? Ink.nsFaint : plain
            (name as NSString).draw(at: CGPoint(x: 11, y: high), withAttributes: [.font: font, .foregroundColor: color])
        }
        for b in spots {
            let (icon, tint): (String, NSColor) = switch b.button {
            case .words, .track(.hidden): (b.on ? "eye.slash.fill" : "eye", b.on ? Ink.nsWarn : Ink.nsSoft)
            case .track(.silent): (b.on ? "speaker.slash.fill" : "speaker.wave.2.fill", b.on ? Ink.nsWarn : Ink.nsSoft)
            case .track(.alone): ("headphones", b.on ? Ink.nsPick : Ink.nsSoft)
            case .track(.locked): (b.on ? "lock.fill" : "lock.open", b.on ? Ink.nsPick : Ink.nsSoft)
            }
            let c = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium).applying(.init(paletteColors: [tint, tint, tint]))
            guard let i = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?.withSymbolConfiguration(c) else { continue }
            i.draw(in: CGRect(x: b.frame.midX - i.size.width / 2, y: b.frame.midY - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        Ink.nsPanel.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: TimelineView.ruler).fill()
        Ink.nsLine.setFill()
        CGRect(x: 0, y: TimelineView.ruler - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
        CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill(using: .sourceOver)
    }

    fileprivate func press(_ b: Button) {
        switch b {
        case .words(let k): s.change(s.p.captionTracks.indices.contains(k) && s.p.captionTracks[k].isOff ? L("Show captions", "Ukázat titulky") : L("Hide captions", "Skrýt titulky"), settled: true) { if $0.captionTracks.indices.contains(k) { $0.captionTracks[k].disabled = $0.captionTracks[k].isOff ? nil : true } }
        case .track(let w): if let r = spots.first(where: { $0.button == b })?.row { s.flip(w, rows[r].kind.name!) }
        }
    }
    override func mouseDown(with e: NSEvent) {
        let at = convert(e.locationInWindow, from: nil)
        guard at.y > TimelineView.ruler, let b = spots.first(where: { $0.frame.insetBy(dx: 0, dy: -4).contains(at) }) else { return }
        go(b)
    }
    private func go(_ b: Spot) { if case .track(let w) = b.button { s.flip(w, rows[b.row].kind.name!) } else { press(b.button) } }

    /// The switches for those who can't see them.
    private final class Element: NSAccessibilityElement {
        var go: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { go(); return true }
    }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        // the same ones every time: nobody else holds on to them, and VoiceOver would lose the one it stands on
        if heard.count != spots.count { heard = spots.map { _ in Element() } }
        return zip(spots, heard).map { b, e in
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(b.name)
            e.setAccessibilityParent(self)
            e.setAccessibilityFrame(window?.convertToScreen(convert(b.frame, to: nil)) ?? .zero)
            e.go = { [weak self] in self?.go(b) }
            return e
        }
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
