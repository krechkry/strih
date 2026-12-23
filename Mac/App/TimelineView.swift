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

/// The timeline: layers for what is seen, nothing for the rest, so it stays quick with hundreds of clips.
@MainActor
final class TimelineView: NSView {
    let s: Session
    static let head: CGFloat = 92, ruler: CGFloat = 26, edge: CGFloat = 8, pad: CGFloat = 9

    enum Kind: Hashable { case words(Int), over(Int), video, sound(Int) }
    struct Row { var kind: Kind; var y: CGFloat; var h: CGFloat }
    struct Item { var id: UUID; var row: Int; var start: Double; var end: Double; var kind: Kind }

    private(set) var rows: [Row] = []
    private(set) var items: [Item] = []
    /// What a drag shows before it is let go. Nothing else on the timeline moves.
    private var held: [UUID: (start: Double, end: Double, dy: CGFloat)] = [:]
    private(set) var px = 80.0
    private(set) var ox: CGFloat = -TimelineView.pad
    private var oy: CGFloat = 0
    private var fitted = false
    /// The person hasn't zoomed: the whole video stays in sight as it grows or gets short.
    private var whole = true

    private let board = CALayer(), bands = CALayer(), stuff = CALayer(), top = CALayer()
    private let rulerLayer = RulerLayer(), playhead = CALayer(), knob = CAShapeLayer(), snapLine = CALayer(), dropLine = CALayer(), marked = CALayer(), lasso = CALayer()
    private var boxes: [UUID: Box] = [:]
    private let joins = CALayer()
    /// Transitions as they lie on the cuts, to click on.
    private var joinSpots: [(id: UUID, frame: CGRect)] = []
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
        for l in [board, bands, stuff, joins, top, snapLine, dropLine, marked, playhead, lasso] { l.actions = Box.still }
        board.masksToBounds = true
        layer!.addSublayer(board)
        board.addSublayer(bands)
        board.addSublayer(marked)
        board.addSublayer(stuff)
        board.addSublayer(joins)
        board.addSublayer(rulerLayer)
        board.addSublayer(top)
        for l in [snapLine, dropLine, playhead, lasso] { top.addSublayer(l) }
        playhead.addSublayer(knob)
        knob.actions = Box.still
        snapLine.isHidden = true; dropLine.isHidden = true; lasso.isHidden = true
        lasso.borderWidth = 1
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
            _ = (s.p, s.picked, s.range, s.snapping, s.closeGaps)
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

    static let heights: (words: CGFloat, over: CGFloat, video: CGFloat, sound: CGFloat) = (26, 38, 84, 40)

    func refresh() {
        let p = p
        var kinds: [Kind] = [], out: [Item] = []
        for k in p.captionTracks.indices where !p.captionTracks[k].cues.isEmpty { kinds.append(.words(k)) }
        let overs = Set(p.overlays.map { $0.track ?? 0 }).sorted()
        kinds += overs.map { .over($0) }
        kinds.append(.video)
        // sounds: the first lane that is free
        var lanes: [Double] = [], lane: [UUID: Int] = [:]
        for a in p.audio.sorted(by: { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }) {
            let l = lanes.firstIndex { $0 <= a.start + 0.001 } ?? lanes.count
            if l == lanes.count { lanes.append(a.end) } else { lanes[l] = a.end }
            lane[a.id] = l
        }
        kinds += lanes.indices.map { .sound($0) }
        for a in p.audio where a.beatsOn == true { _ = BeatCache.shared.beats(a.file) }
        let h = Self.heights
        var y = Self.ruler + 8
        rows = kinds.map { k in
            let height = switch k { case .words: h.words; case .over: h.over; case .video: h.video; case .sound: h.sound }
            defer { y += height + 6 }
            return Row(kind: k, y: y, h: height)
        }
        func row(_ k: Kind) -> Int { kinds.firstIndex(of: k)! }
        for k in p.captionTracks.indices { for q in p.captionTracks[k].cues { out.append(Item(id: q.id, row: row(.words(k)), start: q.start, end: q.end, kind: .words(k))) } }
        for o in p.overlays { let k = Kind.over(o.track ?? 0); out.append(Item(id: o.id, row: row(k), start: o.start, end: o.end, kind: k)) }
        let v = row(.video)
        for (c, start) in p.starts { out.append(Item(id: c.id, row: v, start: start, end: start + c.duration, kind: .video)) }
        for a in p.audio { let k = Kind.sound(lane[a.id]!); out.append(Item(id: a.id, row: row(k), start: a.start, end: a.end, kind: k)) }
        items = out
        if bounds.width > 200, !items.isEmpty {
            let part = length * px / Double(max(1, wide))
            if !fitted || (whole && (part > 1 || part < 0.45)) { fitted = true; fit() }
        }
        clampScroll()
        s.zoom.set(px)
        place()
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
        if !fitted, bounds.width > 200, !items.isEmpty { fitted = true; fit() } else { clampScroll(); place() }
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
            l.backgroundColor = Ink.nsPanel.withAlphaComponent(rows[k].kind == .video ? 0.75 : 0.4).cgColor
        }
        // what is on them
        var seen = Set<UUID>()
        let p = p
        let clips = Dictionary(p.clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), sounds = Dictionary(p.audio.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let layers = Dictionary(p.overlays.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (n, i) in items.enumerated() {
            let h = held[i.id], a = h?.start ?? i.start, b = h?.end ?? i.end
            let x0 = x(a), x1 = x(b)
            guard x1 > -40, x0 < wide + 40 else { continue }
            // (the project may be a step ahead of the items, the next refresh is on its way)
            let look: Box.What
            switch i.kind {
            case .words(let k):
                guard p.captionTracks.indices.contains(k), let q = p.captionTracks[k].cues.first(where: { $0.id == i.id }) else { continue }
                look = .words(q.text, off: p.captionTracks[k].isOff)
            case .over:
                guard let o = layers[i.id] else { continue }
                look = .layer(o, at: a, from: h.map { _ in i.start })
            case .video:
                guard let c = clips[i.id] else { continue }
                look = .clip(c, name: Files.name(c.mediaFile), head: a - i.start)
            case .sound:
                guard let o = sounds[i.id] else { continue }
                look = .sound(o, head: a - i.start, moved: h.map { $0.end - $0.start == i.end - i.start } ?? false, duck: s.p.autoMix?.duck(for: o.id))
            }
            seen.insert(i.id)
            let box = boxes[i.id] ?? { let n = Box(); boxes[i.id] = n; stuff.addSublayer(n); return n }()
            let r = rows[i.row]
            let f = CGRect(x: x0 + 0.5, y: r.y - oy + (h?.dy ?? 0), width: max(2, x1 - x0 - 1), height: r.h)
            box.contentsScale = scale
            box.zPosition = h != nil ? 2 : CGFloat(n) / CGFloat(items.count + 1)
            box.show(look, f, px: px, seen: -40...(wide + 40), picked: s.picked.contains(i.id), over: hover == i.id, scale: scale)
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
        dropLine.backgroundColor = Ink.nsPick.cgColor
        lasso.borderColor = Ink.nsPick.cgColor
        lasso.backgroundColor = Ink.nsPick.withAlphaComponent(0.1).cgColor
        putPlayhead()
    }

    /// A small bow tie on every cut with a transition, as wide as the transition is long.
    private func drawJoins(_ scale: CGFloat) {
        joinSpots = []
        if drag == nil, let r = rows.first(where: { $0.kind == .video }) {
            var before = 0.0
            for (c, start) in p.starts {
                // clips without spare footage lie over each other, the sign is in the middle of that
                let mid = max(start, (start + before) / 2)
                before = start + c.duration
                guard c.cut != nil, !c.isGap else { continue }
                let w = max(18, CGFloat((c.cut?.duration ?? 0) * px)), f = CGRect(x: x(mid) - w / 2, y: r.y - oy + (r.h - 26) / 2 - 9, width: w, height: 18)
                if f.maxX > -20, f.minX < wide + 20 { joinSpots.append((c.id, f)) }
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
            let (id, f) = joinSpots[k], on = s.picked == [id]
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
        let at = convert(e.locationInWindow, from: nil).x - Self.head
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
        case nothing, ruler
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
        if let j = joinSpots.first(where: { abs($0.frame.midX - q.x) < 9 && $0.frame.contains(CGPoint(x: q.x, y: q.y)) }) { return .item(j.id) }
        guard let r = rows.indices.first(where: { q.y >= rows[$0].y - oy && q.y < rows[$0].y - oy + rows[$0].h }) else { return .nothing }
        let here = items.filter { $0.row == r }
        let gaps = Set(p.clips.filter(\.isGap).map(\.id))
        let e = Self.edge
        // a cut: the end of one, the middle, the start of the other
        if rows[r].kind == .video {
            for (a, b) in zip(here, here.dropFirst()) where abs(q.x - x(b.start)) < e + 2 && !gaps.contains(a.id) && !gaps.contains(b.id) {
                let d = q.x - x(b.start), room = min(CGFloat((a.end - a.start) * px), CGFloat((b.end - b.start) * px))
                if room < 24 { break }
                return abs(d) <= 3 ? .roll(a.id, b.id) : d < 0 ? .edge(a.id, leading: false) : .edge(b.id, leading: true)
            }
        }
        guard let i = here.last(where: { q.x >= x($0.start) - 3 && q.x <= x($0.end) + 3 }) else { return .nothing }
        let w = x(i.end) - x(i.start), reach = min(e, w / 4)
        if case .sound = i.kind, q.y < rows[r].y - oy + 12, w > 40, let a = p.audio.first(where: { $0.id == i.id }) {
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
        default: .arrow
        }
    }

    // MARK: Snapping

    /// Where things catch: cuts, edges of everything, the playhead, the marks, the start.
    private func catches(but: Set<UUID>) -> [Double] {
        var c = [0, s.stage.time]
        for i in items where !but.contains(i.id) { c.append(i.start); c.append(i.end) }
        if let r = s.range { c += [r.lowerBound, r.upperBound] }
        for a in p.audio where a.beatsOn == true { c += a.timelineBeats }
        return c
    }
    /// `ends`: the times that can catch. Gives back how much to add so the nearest one sits exactly.
    private func snap(_ ends: [Double], _ to: [Double]) -> (Double, Double)? {
        guard s.snapping, !NSEvent.modifierFlags.contains(.command) else { return nil }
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
        case move([Item], from: CGPoint)
        case edge(Item, leading: Bool, from: CGFloat)
        case roll(Item, Item, from: CGFloat)
        case fade(UUID, leading: Bool)
        case lasso(CGPoint, Set<UUID>)
    }
    private var drag: Drag?
    private var last = CGPoint.zero
    private var catching: [Double] = []

    override func mouseDown(with e: NSEvent) {
        (window as? MainWindow)?.endTyping()
        window?.makeFirstResponder(self)
        let at = convert(e.locationInWindow, from: nil)
        last = at
        let sp = spot(at), add = e.modifierFlags.contains(.shift) || e.modifierFlags.contains(.command)
        s.shelfPick = []
        switch sp {
        case .ruler:
            s.stage.pause()
            drag = .scrub
            scrub(at)
        case .mark(let start): drag = .mark(start: start)
        case .nothing:
            if !add { s.picked = [] }
            s.stage.pause()
            s.stage.seek(max(0, time(at.x - Self.head)))
            drag = .lasso(at, add ? s.picked : [])
        case .item(let id):
            if e.clickCount == 2 { s.openItem(id); return }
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
            s.picked = [a, b]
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
        go(at)
        pull()
    }

    private func go(_ at: CGPoint) {
        switch drag {
        case .scrub: scrub(at)
        case .mark(let start):
            let t = s.stage.grid(max(0, time(at.x - Self.head))), r = s.range ?? 0...0
            let a = start ? min(t, r.upperBound - 0.1) : r.lowerBound, b = start ? r.upperBound : max(t, r.lowerBound + 0.1)
            s.range = max(0, a)...b
        case .press(let id, let from, _):
            guard hypot(at.x - from.x, at.y - from.y) > 4 else { return }
            if !s.picked.contains(id) { s.picked.insert(id) }
            let moving = items.filter { s.picked.contains($0.id) }
            // clips and the rest don't go together: what is under the mouse decides
            let main = item(id)?.kind == .video
            let some = moving.filter { ($0.kind == .video) == main }
            guard !some.isEmpty else { return }
            s.stage.pause()
            catching = catches(but: Set(some.map(\.id)))
            drag = .move(some, from: CGPoint(x: from.x + ox, y: from.y + oy))
            NSCursor.closedHand.set()
            go(at)
        case .move(let some, let from): move(some, CGPoint(x: at.x + ox - from.x, y: at.y + oy - from.y), at)
        case .edge(let i, let l, let from): trim(i, l, Double(at.x - from) / px)
        case .roll(let a, let b, let from):
            guard let k = p.index(a.id) else { return }
            var d = Double(at.x - from) / px
            if let c = snap([b.start + d], catching) { d += c.0; showSnap(c.1) } else { showSnap(nil) }
            d = p.rollRange(k).clamp(s.stage.grid(b.start + d) - b.start)
            held = [a.id: (a.start, a.end + d, 0), b.id: (b.start + d, b.end, 0)]
            amount = d
            place()
            peek(a, b, by: d)
            say("\(frames(d))", at)
        case .fade(let id, let l):
            guard let i = item(id) else { return }
            let t = time(at.x - Self.head), v = min(Fade.most, max(0, l ? t - i.start : i.end - t))
            s.preview { q in if let k = q.audio.firstIndex(where: { $0.id == id }) { if l { q.audio[k].fadeIn = v > 0.05 ? v : nil } else { q.audio[k].fadeOut = v > 0.05 ? v : nil } } }
            say((l ? L("Fades in ", "Náběh ") : L("Fades out ", "Doběh ")) + v.secs, at)
        case .lasso(let from, let had):
            let r = CGRect(x: min(from.x, at.x), y: min(from.y, at.y), width: abs(at.x - from.x), height: abs(at.y - from.y))
            guard r.width > 4 || r.height > 4 else { return }
            lasso.isHidden = false
            lasso.frame = r.offsetBy(dx: -Self.head, dy: 0)
            s.picked = had.union(items.filter { i in
                CGRect(x: x(i.start) + Self.head, y: rows[i.row].y - oy, width: CGFloat((i.end - i.start) * px), height: rows[i.row].h).intersects(r)
            }.map(\.id))
        case nil: break
        }
    }

    /// Near the edge of the window the timeline goes on by itself.
    private var puller: Timer?
    private func pull() {
        let x = last.x - Self.head, speed: CGFloat = x > wide - 20 ? (x - wide + 20) / 4 : x < 12 && ox > -Self.pad ? (x - 12) / 4 : 0
        if case .lasso = drag { return }
        guard speed != 0, drag != nil else { puller?.invalidate(); puller = nil; return }
        guard puller == nil else { return }
        puller = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.drag != nil else { return }
                let x = self.last.x - Self.head
                self.ox = max(-Self.pad, self.ox + (x > self.wide - 20 ? min(18, (x - self.wide + 20) / 4) : max(-18, (x - 12) / 4)))
                self.place()
                self.go(self.last)
                self.pull()
            }
        }
    }

    private func scrub(_ at: CGPoint) {
        var t = max(0, time(at.x - Self.head))
        if let c = snap([t], items.filter { $0.kind == .video }.flatMap { [$0.start, $0.end] }) { t = c.1 } else { t = s.stage.grid(t) }
        s.stage.seek(t)
    }

    private var amount = 0.0
    private var target: (t: Double, row: Int)?

    /// Things in the hand. Clips on the main track go between the others (gaps closed) or lie down where they are let go.
    private func move(_ some: [Item], _ d: CGPoint, _ at: CGPoint) {
        var dt = Double(d.x) / px
        let main = some[0].kind == .video, a = some.map(\.start).min()!, b = some.map(\.end).max()!
        dt = max(dt, -a)
        let order = main && s.closeGaps
        if !order {
            if let c = snap([a + dt, b + dt], catching) { dt += c.0; showSnap(c.1) } else { showSnap(nil); dt = s.stage.grid(a + dt) - a }
        }
        amount = dt
        held = [:]
        // off the main track upwards: it goes over the video
        let up = main && at.y < (rows.first { $0.kind == .video }?.y ?? 0) - oy - 4
        lift = up
        for i in some { held[i.id] = (i.start + dt, i.end + dt, order || up || !main ? d.y : 0) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropLine.isHidden = !(order && !up)
        if order, !up {
            let ids = Set(some.map(\.id)), t = time(at.x - Self.head)
            // on what is there now: the cut nearest to the mouse
            let rest = p.starts.filter { !ids.contains($0.clip.id) }
            let to = rest.first { t < $0.start + $0.clip.duration / 2 }
            let line = to?.start ?? (rest.last.map { $0.start + $0.clip.duration } ?? 0)
            before = .some(to?.clip.id)
            let r = rows.first { $0.kind == .video }!
            dropLine.frame = CGRect(x: x(line) - 1.5, y: r.y - oy - 4, width: 3, height: r.h + 8)
            dropLine.cornerRadius = 1.5
        }
        CATransaction.commit()
        place()
    }
    private var before: UUID??
    private var lift = false

    private func trim(_ i: Item, _ l: Bool, _ by: Double) {
        var d = by
        let e = l ? i.start : i.end
        if let c = snap([e + d], catching) { d += c.0; showSnap(c.1) } else { showSnap(nil); d = s.stage.grid(e + d) - e }
        let len = i.end - i.start
        var r: ClosedRange<Double> = 0.1...36000
        var most = true
        switch i.kind {
        case .video: if let c = p.clips.first(where: { $0.id == i.id }) { r = c.trimLengthRange(leading: l) }
        case .over: if case .video(_, let long, let from) = p.overlays.first(where: { $0.id == i.id })?.kind, let o = p.overlays.first(where: { $0.id == i.id }), !o.isCurved { r = 0.1...(l ? len + from / o.speed : (long - from) / o.speed) } else { most = false }
        case .sound: if let a = p.audio.first(where: { $0.id == i.id }) { r = 0.1...(l ? len + a.inPoint / max(0.01, a.speed) : (a.sourceDuration - a.inPoint) / max(0.01, a.speed)) }
        case .words(let k):
            let q = p.captionTracks[k].cues, n = q.firstIndex { $0.id == i.id } ?? 0
            r = 0.1...(l ? i.end - (n > 0 ? q[n - 1].end : 0) : (n + 1 < q.count ? q[n + 1].start : 36000) - i.start)
            most = false
        }
        if l, i.kind != .video || !s.closeGaps { r = r.lowerBound...min(r.upperBound, i.end) }
        let want = l ? len - d : len + d, now = r.lowerBound <= r.upperBound ? r.clamp(want) : len
        d = l ? len - now : now - len
        amount = now
        held = [i.id: l ? (i.start + d, i.end, 0) : (i.start, i.end + d, 0)]
        place()
        peek(i, leading: l, by: d)
        let end = most && want > now + 0.01
        say(end ? L("No more footage here", "Dál už záběr nemá") : "\(frames(d)), \(L("now", "teď")) \(now.secs)", last)
    }

    private func frames(_ d: Double) -> String {
        let n = Int((d / s.stage.frame).rounded())
        return (n > 0 ? "+" : n < 0 ? "-" : "") + Tongue.count(abs(n), ("frame", "frames"), ("snímek", "snímky", "snímků"))
    }
    private func say(_ t: String, _ at: CGPoint) { bubble.say(t, CGPoint(x: at.x, y: max(Self.ruler, at.y - 40)), in: bounds) }

    override func mouseUp(with e: NSEvent) {
        let d = drag
        let at = convert(e.locationInWindow, from: nil)
        drag = nil
        puller?.invalidate(); puller = nil
        showSnap(nil)
        bubble.isHidden = true
        lasso.isHidden = true
        dropLine.isHidden = true
        let was = held
        held = [:]
        s.peek = nil
        let closing = s.closeGaps
        switch d {
        case .press(let id, _, let add): if !add { s.picked = [id] }
        case .edge(let i, let l, _):
            guard was[i.id] != nil, abs(amount - (i.end - i.start)) > 0.0005 else { break }
            let now = amount, id = i.id
            animate()
            switch i.kind {
            case .video:
                // the playhead shows the edge that was made
                let at = l && closing ? i.start : l ? i.end - now : i.start + now - s.stage.frame
                s.change(L("Trim", "Zkrátit"), at: at, still: !closing) { $0.trim(id, leading: l, toLength: now, close: closing) }
            case .over:
                s.change(L("Trim", "Zkrátit")) { q in
                    guard let k = q.overlays.firstIndex(where: { $0.id == id }) else { return }
                    q.overlays[k] = q.overlays[k].withLength(now, leading: l)
                }
            case .sound:
                s.change(L("Trim the sound", "Zkrátit zvuk")) { q in
                    guard let k = q.audio.firstIndex(where: { $0.id == id }) else { return }
                    let a = q.audio[k]
                    if l { q.audio[k].start = a.end - now; q.audio[k].inPoint = max(0, a.inPoint + (a.duration - now) * a.speed) }
                    q.audio[k].duration = now
                }
            case .words:
                s.change(L("Caption timing", "Časování titulku")) { q in q.cue(id) { c in if l { c.start = c.end - now } else { c.end = c.start + now } } }
            }
        case .roll(let a, let b, _):
            guard !was.isEmpty, abs(amount) > 0.0005 else { break }
            let by = amount
            s.change(L("Move the cut", "Posunout střih"), at: b.start + by) { $0.roll(a.id, b.id, by: by) }
        case .move(let some, _):
            guard !was.isEmpty else { break }
            drop(some, at, closing)
        case .fade: s.keepPreview(L("Fade", "Náběh a doběh"))
        default: break
        }
        before = nil
        lift = false
        place()
        point(e)
    }

    private func drop(_ some: [Item], _ at: CGPoint, _ closing: Bool) {
        let ids = Set(some.map(\.id)), dt = amount
        if some[0].kind == .video {
            if lift { return s.liftOver(ids, by: dt) }
            if closing {
                guard let b = before else { return }
                animate()
                s.change(L("Move the clip", "Přesunout klip")) { $0.reorder(ids, before: b) }
            } else if abs(dt) > 0.0005 {
                s.change(L("Move the clip", "Přesunout klip"), still: true) { $0.moveOver(ids, by: dt) }
            }
            return
        }
        // up or down: another row
        let row = some.count == 1 ? rows.first { at.y >= $0.y - oy - 3 && at.y < $0.y - oy + $0.h + 3 } : nil
        var to: Int?
        if case .over(let from) = some[0].kind, some.count == 1 {
            let first = rows.first { if case .over = $0.kind { true } else { false } }
            if case .over(let r) = row?.kind { if r != from { to = r } } else if let first, at.y < first.y - oy { to = -1 }
        }
        guard abs(dt) > 0.0005 || to != nil else { return }
        s.change(L("Move", "Posunout")) { q in
            for k in q.overlays.indices where ids.contains(q.overlays[k].id) { q.overlays[k].start = max(0, q.overlays[k].start + dt) }
            for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k].start = max(0, q.audio[k].start + dt) }
            for k in q.captionTracks.indices {
                for n in q.captionTracks[k].cues.indices where ids.contains(q.captionTracks[k].cues[n].id) { q.captionTracks[k].cues[n].shift(dt) }
                q.captionTracks[k].cues.sort { $0.start < $1.start }
            }
            if let to { q.moveOverlay(some[0].id, toRow: to) }
        }
    }

    /// The next refresh slides things to their new places.
    private func animate() {}

    private func peek(_ i: Item, leading: Bool, by d: Double) {
        guard i.kind == .video, let k = p.index(i.id) else { return }
        let c = p.clips[k], fr = s.stage.frame
        func name(_ c: Clip) -> String { Files.name(c.mediaFile) }
        func side(_ c: Clip, _ src: Double, _ moves: Bool) -> Peek.Side? { c.isGap ? nil : Peek.Side(clip: c, at: src, name: name(c), moves: moves) }
        if leading {
            let before = k > 0 ? side(p.clips[k - 1], p.clips[k - 1].outPoint - fr * p.clips[k - 1].speed, false) : nil
            s.show(Peek(left: before, right: side(c, c.trimmed(toLength: c.duration - d, leading: true).inPoint, true)))
        } else {
            let after = k + 1 < p.clips.count ? side(p.clips[k + 1], p.clips[k + 1].inPoint, false) : nil
            s.show(Peek(left: side(c, c.trimmed(toLength: c.duration + d, leading: false).outPoint - fr * c.speed, true), right: after))
        }
    }
    private func peek(_ a: Item, _ b: Item, by d: Double) {
        guard let i = p.index(a.id), let j = p.index(b.id) else { return }
        let x = p.clips[i], y = p.clips[j]
        s.show(Peek(left: .init(clip: x, at: x.trimmed(toLength: x.duration + d, leading: false).outPoint - s.stage.frame * x.speed, name: Files.name(x.mediaFile), moves: true),
                    right: .init(clip: y, at: y.trimmed(toLength: y.duration - d, leading: true).inPoint, name: Files.name(y.mediaFile), moves: true)))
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
        let at = convert(i.draggingLocation, from: nil), r = rows.first { $0.kind == .video } ?? Row(kind: .video, y: Self.ruler + 8, h: Self.heights.video)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        dropLine.isHidden = false
        dropLine.opacity = 1
        dropLine.cornerRadius = 1.5
        if let (kind, _) = i.draggingPasteboard.string(forType: .string).flatMap(PanelDrag.read) {
            setHover(nil)
            switch kind {
            case .sound:
                dropLine.frame = CGRect(x: x(landingFree(at)) - 1.5, y: Self.ruler, width: 3, height: bounds.height - Self.ruler)
            case .cut:
                guard let id = s.nearCut(to: time(at.x - Self.head)), let c = item(id) else { dropLine.isHidden = true; return [] }
                dropLine.frame = CGRect(x: x(c.start) - 1.5, y: r.y - oy - 4, width: 3, height: r.h + 8)
            case .look, .effect:
                dropLine.isHidden = true
                guard let id = under(at) else { return [] }
                setHover(id)
            }
            return .copy
        }
        let (t, how) = landing(at)
        dropLine.frame = how == .over ? CGRect(x: x(t), y: r.y - oy - 44, width: 90, height: 38) : CGRect(x: x(t) - 1.5, y: r.y - oy - 4, width: 3, height: r.h + 8)
        if how == .over { dropLine.cornerRadius = 6; dropLine.opacity = 0.5 }
        return .copy
    }
    override func draggingExited(_ i: NSDraggingInfo?) { dropLine.isHidden = true; dropLine.opacity = 1; setHover(nil) }
    override func draggingEnded(_ i: NSDraggingInfo) { dropLine.isHidden = true; dropLine.opacity = 1; setHover(nil) }

    /// The clip or the picture over the video under the mouse.
    private func under(_ at: CGPoint) -> UUID? {
        let q = CGPoint(x: at.x - Self.head, y: at.y)
        guard let i = items.last(where: { q.x >= x($0.start) && q.x <= x($0.end) && q.y >= rows[$0.row].y - oy && q.y < rows[$0.row].y - oy + rows[$0.row].h }) else { return nil }
        return p.clips.contains { $0.id == i.id && !$0.isGap } || p.overlays.contains { $0.id == i.id && $0.isMedia } ? i.id : nil
    }
    private func landingFree(_ at: CGPoint) -> Double {
        let t = max(0, time(at.x - Self.head))
        return snap([t], catches(but: []))?.1 ?? t
    }

    /// Where footage let go here lands: over the video above the main track, otherwise at the nearest cut (gaps closed)
    /// or exactly here.
    func landing(_ at: CGPoint) -> (Double, Session.Put) {
        var t = max(0, time(at.x - Self.head))
        let v = rows.first { $0.kind == .video }
        if let v, !p.clips.isEmpty, at.y < v.y - oy { if let c = snap([t], catches(but: [])) { t = c.1 }; return (t, .over) }
        if s.closeGaps { return (p.cutTimes.min { abs($0 - t) < abs($1 - t) } ?? 0, .insert) }
        if let c = snap([t], catches(but: [])) { t = c.1 }
        return (min(t, p.duration), .overwrite)
    }

    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let at = convert(i.draggingLocation, from: nil), (t, how) = landing(at), b = i.draggingPasteboard
        if let (kind, id) = b.string(forType: .string).flatMap(PanelDrag.read) {
            switch kind {
            case .sound: if let m = SoundLibrary.shared.items.first(where: { $0.id == id }) { s.add(m, at: landingFree(at)) }
            case .cut: s.transition(CutTransition(key: id), at: s.nearCut(to: time(at.x - Self.head)))
            case .look: if let u = under(at) { s.look(id == "none" ? nil : id, on: [u]) }
            case .effect: if let u = under(at), let k = FXKind(rawValue: id) { s.effect(k, on: [u]) }
            }
            return true
        }
        if let text = b.string(forType: .string), text.hasPrefix(ShelfDrag.mark) {
            s.put(ShelfDrag.files(text).compactMap { f in s.shots.first { $0.file == f } }, at: t, how: how)
            return true
        }
        guard let urls = b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        s.bring(urls, at: t, how: how)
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
        case clip(Clip, name: String, head: Double)
        case layer(Overlay, at: Double, from: Double?)
        case words(String, off: Bool)
        /// `duck`: where it goes down under someone's words.
        case sound(AudioItem, head: Double, moved: Bool, duck: AutoMixDuck?)
    }
    static let still: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "sublayers": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(),
                                            "borderColor": NSNull(), "borderWidth": NSNull(), "opacity": NSNull(), "frame": NSNull(), "path": NSNull(), "zPosition": NSNull(), "string": NSNull(), "foregroundColor": NSNull()]
    private let tiles = CALayer(), wave = CAShapeLayer(), fade = CAShapeLayer(), beats = CAShapeLayer(), plate = CALayer(), label = CATextLayer(), ring = CALayer(), grip = CALayer(), grip2 = CALayer()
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
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func forget() { waveKey = ""; textKey = "" }

    @MainActor
    func show(_ w: What, _ f: CGRect, px: Double, seen: ClosedRange<CGFloat>, picked: Bool, over: Bool, scale: CGFloat) {
        frame = f
        ring.frame = bounds
        ring.borderWidth = picked ? 2 : over ? 1 : 0
        ring.borderColor = (picked ? Ink.nsPick : Ink.nsText.withAlphaComponent(0.4)).cgColor
        let from = max(0, seen.lowerBound - f.minX), to = min(f.width, seen.upperBound - f.minX)
        var text = "", dark = true, line: CGFloat = 0
        opacity = 1
        grip.isHidden = true; grip2.isHidden = true; fade.isHidden = true; beats.isHidden = true
        switch w {
        case .clip(let c, let name, let head):
            if c.isGap {
                backgroundColor = Ink.nsBack.cgColor
                ring.borderWidth = picked ? 2 : 1
                if !picked { ring.borderColor = Ink.nsLine.cgColor }
                hide()
                return
            }
            backgroundColor = Ink.nsClip.cgColor
            opacity = c.isOff ? 0.35 : 1
            let film = c.still ? f.height : f.height - 26, rt = c.retime
            tile(c.mediaFile, CGRect(x: 0, y: 0, width: f.width, height: film), c.aspect ?? 1.78, from...max(from, to)) { x in rt.source(atLocal: max(0, Double(x) / px + head)) }
            if c.still { wave.isHidden = true; waveKey = "" }
            else { draw(c.mediaFile, CGRect(x: 0, y: film, width: f.width, height: 26), from, to, "\(c.id)\(c.inPoint)\(c.speed)\(head)", gain: c.volume, color: Ink.nsWave.cgColor, px) { rt.source(atLocal: $0 + head) } }
            text = name + (c.speedLabel.map { "  \($0)" } ?? "") + (c.fxs.isEmpty && c.filter == nil ? "" : "  fx")
        case .layer(let o, let at, let was):
            opacity = o.isOff ? 0.35 : 1
            if case .video(let file, _, _) = o.kind {
                backgroundColor = Ink.nsClip.cgColor
                let cut = was.map { at - $0 } ?? 0, live = o
                tile(file, bounds, o.aspect ?? 1.78, from...max(from, to)) { x in live.sourceTime(at: live.start + max(0, Double(x) / px + cut)) }
                text = Files.name(file)
            } else {
                tiles.isHidden = true
                backgroundColor = Ink.nsLayer.cgColor
                text = o.title.replacingOccurrences(of: "\n", with: " ")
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
            line = 5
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
        // the name stays in sight while a long clip goes past the edge
        let lx = max(7, 7 - f.minX), lw = f.width - lx - 6
        label.isHidden = lw < 18
        label.frame = CGRect(x: lx, y: line == 0 ? 4 : line, width: max(0, lw), height: 16)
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
        let film = { if case .clip = w { return true }; if case .layer(let o, _, _) = w { return o.kind.isVideo }; return false }()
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
    private var ox: CGFloat = 0, px = 80.0, ink = NSColor.gray, line = NSColor.gray.cgColor, step = 1.0, fps = 30.0
    private var range: ClosedRange<Double>?, pick = NSColor.gray.cgColor
    override init() { super.init(); actions = Box.still; needsDisplayOnBoundsChange = true }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    func show(ox: CGFloat, px: Double, back: CGColor, ink: NSColor, line: CGColor, frame f: Double, range: ClosedRange<Double>?, pick: CGColor) {
        (self.ox, self.px, self.ink, self.line, self.range, self.pick) = (ox, px, ink.usingColorSpace(.sRGB) ?? ink, line, range, pick)
        fps = (1 / f).rounded()
        step = [f, f * 2, f * 5, f * 10, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600].first { $0 * px >= 72 } ?? 3600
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
            for q in 1..<4 { c.fill(CGRect(x: (x + CGFloat(step * px) * CGFloat(q) / 4).rounded(), y: bounds.height - 6, width: 1, height: 6)) }
            // under a second it counts frames
            let whole = (t + 0.0001).rounded(.down), fr = Int(((t - whole) * fps).rounded())
            let s = step < 1 && fr > 0 ? "+\(fr)" : (t + 0.0001).clock
            (s as NSString).draw(at: CGPoint(x: x + 5, y: 6), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: ink])
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The names of the tracks, with a switch for those that can be silent or hidden.
final class TrackHeads: NSView {
    let s: Session
    private var rows: [TimelineView.Row] = [], oy: CGFloat = 0
    init(_ s: Session) { self.s = s; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func show(_ r: [TimelineView.Row], _ y: CGFloat) { rows = r; oy = y; needsDisplay = true }

    private func isOff(_ k: TimelineView.Kind) -> Bool? {
        switch k {
        case .words(let t): s.p.captionTracks.indices.contains(t) ? s.p.captionTracks[t].isOff : nil
        case .sound(let l): s.lane(l).map { ids in s.p.audio.filter { ids.contains($0.id) }.allSatisfy(\.isOff) }
        default: nil
        }
    }

    override func draw(_ dirty: NSRect) {
        Ink.nsBack.setFill()
        bounds.fill()
        for r in rows {
            let (name, icon): (String, String) = switch r.kind {
            case .words(let k): (k == 0 ? L("Captions", "Titulky") : L("Captions", "Titulky") + " \(k + 1)", "captions.bubble")
            case .over: (L("On top", "Přes video"), "square.on.square")
            case .video: ("Video", "film")
            case .sound(let l): (l == 0 ? L("Music", "Hudba") : L("Sound", "Zvuk") + " \(l + 1)", "music.note")
            }
            let y = r.y - oy, mid = y + r.h / 2, off = isOff(r.kind)
            (name as NSString).draw(with: CGRect(x: 12, y: mid - 7, width: off == nil ? 76 : 54, height: 15), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: off == true ? Ink.nsFaint : Ink.nsSoft])
            _ = icon
            if let off {
                let n = if case .words = r.kind { off ? "eye.slash" : "eye" } else { off ? "speaker.slash.fill" : "speaker.wave.2.fill" }
                let c = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium).applying(.init(paletteColors: [off ? Ink.nsWarn : Ink.nsFaint]))
                if let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(c) {
                    i.draw(in: CGRect(x: 72 - i.size.width / 2 + 4, y: mid - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
        Ink.nsPanel.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: TimelineView.ruler).fill()
        Ink.nsLine.setFill()
        CGRect(x: 0, y: TimelineView.ruler - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
        CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill(using: .sourceOver)
    }

    override func mouseDown(with e: NSEvent) {
        let at = convert(e.locationInWindow, from: nil)
        guard at.x > 58, let r = rows.first(where: { at.y >= $0.y - oy && at.y < $0.y - oy + $0.h }), let off = isOff(r.kind) else { return }
        switch r.kind {
        case .words(let k): s.change(off ? L("Show captions", "Ukázat titulky") : L("Hide captions", "Skrýt titulky")) { if $0.captionTracks.indices.contains(k) { $0.captionTracks[k].disabled = off ? nil : true } }
        case .sound(let l):
            guard let ids = s.lane(l) else { return }
            s.change(off ? L("Sound on", "Zapnout zvuk") : L("Sound off", "Vypnout zvuk")) { q in for k in q.audio.indices where ids.contains(q.audio[k].id) { q.audio[k].disabled = off ? nil : true } }
        default: break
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
