import AVFoundation
import SwiftUI
@testable import Bombocut

/// The player's picture. Texts, captions, layers and the selected clip can be moved and resized in it with the mouse.
struct StageHost: NSViewRepresentable {
    let s: Session, picture: CGRect
    /// A look closer at a part of the picture (nil: the whole picture always).
    var lens: Lens?
    func makeNSView(context: Context) -> StageView { StageView(s, lens) }
    func updateNSView(_ v: StageView, context: Context) {
        _ = (s.picked, s.p, s.guides, s.track, s.tab, s.page, s.gridsSeen, lens?.zoom, lens?.x, lens?.y)
        _ = (s.follow?.phase, s.follow?.box, s.follow?.live)
        v.mode = s.inPicture
        v.whole = picture
        v.needsMarks()
    }
}

/// How close the player looks at its picture. Only for the eyes: neither the video nor its export changes.
@MainActor @Observable
final class Lens {
    /// 1: the whole picture.
    private(set) var zoom = 1.0
    /// What is in the middle of the player, in parts of the picture from its middle.
    private(set) var x = 0.0
    private(set) var y = 0.0
    var isWhole: Bool { zoom <= 1.0001 }
    static let most = 24.0
    /// The place for the whole picture, the room around it that is seen, and how many pixels of the video go across it.
    @ObservationIgnored fileprivate var fit = CGRect.zero
    @ObservationIgnored fileprivate var room = CGRect.zero
    @ObservationIgnored fileprivate var pixels = 1.0
    /// Goes up when the player gets another size, for the percents.
    private(set) var sized = 0
    fileprivate func put(_ f: CGRect, in r: CGRect, _ px: Double) {
        guard f != fit || r != room || px != pixels else { return }
        (fit, room, pixels) = (f, r, px)
        (x, y) = held(x, y, zoom)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.sized += 1 } }
    }

    /// Where the picture lies when seen like this.
    func rect() -> CGRect {
        let w = fit.width * zoom, h = fit.height * zoom
        return CGRect(x: fit.midX - w / 2 - x * w, y: fit.midY - h / 2 - y * h, width: w, height: h)
    }
    /// 100: one pixel of the video on one pixel of the screen.
    var percent: Int { _ = sized; return Int((zoom * 100 * fit.width / max(1, pixels)).rounded()) }

    /// The picture never leaves the player: as soon as it is bigger than the room its edge stops at the edge.
    private func held(_ x: Double, _ y: Double, _ z: Double) -> (Double, Double) {
        guard z > 1.0001, fit.width > 0, fit.height > 0 else { return (0, 0) }
        func one(_ v: Double, _ size: Double, _ a: Double, _ b: Double) -> Double {
            // a, b: how far the room goes before and after the middle of the whole picture
            let most = (size / 2 - a) / size, least = -(size / 2 - b) / size
            return most <= 0 && least >= 0 ? 0 : min(max(v, min(least, 0)), max(most, 0))
        }
        let w = fit.width * z, h = fit.height * z
        return (one(x, w, room.maxX - fit.midX, fit.midX - room.minX), one(y, h, room.maxY - fit.midY, fit.midY - room.minY))
    }

    /// Closer or further, the point `at` of the player stays under the mouse.
    func zoom(to new: Double, at: CGPoint? = nil) {
        guard fit.width > 0 else { return }
        var z = min(max(new, 1), Self.most)
        if z < 1.02, z < zoom { z = 1 }
        let r = rect(), at = at ?? CGPoint(x: room.midX, y: room.midY)
        let u = (at.x - r.midX) / r.width, v = (at.y - r.midY) / r.height
        // u and v have to be under the mouse again
        let nx = u - (at.x - fit.midX) / (fit.width * z), ny = v - (at.y - fit.midY) / (fit.height * z)
        zoom = z
        (x, y) = held(nx, ny, z)
    }
    func by(_ f: Double, at: CGPoint? = nil) { zoom(to: zoom * f, at: at) }
    func move(_ dx: Double, _ dy: Double) {
        guard !isWhole else { return }
        (x, y) = held(x - dx / (fit.width * zoom), y - dy / (fit.height * zoom), zoom)
    }
    func percent(_ p: Double) { zoom(to: p / 100 * pixels / max(1, fit.width)) }
    func reset() { (zoom, x, y) = (1, 0, 0) }
}

/// The percents next to the player and a choice of them.
struct LensButton: View {
    let lens: Lens
    @State private var open = false
    static var help: String { L("How close you look at the picture here, the video doesn't change. Spread two fingers on it or turn the wheel with ⌘, a double click shows all of it.",
                                "Jak zblízka se tady na obraz díváš, video se nemění. Roztáhni na něm dva prsty nebo toč kolečkem s ⌘, dvojklik ukáže zase celý.") }
    var body: some View {
        Button { open.toggle() } label: {
            Text("\(lens.percent) %").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(lens.isWhole ? Ink.soft : Ink.pick).frame(minWidth: 42)
        }.buttonStyle(Plain(bare: true)).help(Self.help).accessibilityLabel(L("Zoom of the picture", "Přiblížení obrazu"))
            .popover(isPresented: $open, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    row(L("Whole picture", "Celý obraz"), lens.isWhole) { lens.reset() }
                    ForEach([50, 100, 200, 400], id: \.self) { n in row("\(n) %", !lens.isWhole && lens.percent == n) { lens.percent(Double(n)) } }
                }.padding(8)
            }
    }
    private func row(_ t: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button { go(); open = false } label: { Text(t).font(.body13).foregroundStyle(on ? Ink.pick : Ink.text).frame(width: 110, alignment: .leading).padding(.vertical, 4).padding(.horizontal, 8).contentShape(Rectangle()) }
            .buttonStyle(.plain)
    }
}

final class StageView: NSView {
    let s: Session
    let lens: Lens
    /// The picture's place when all of it is seen, and where it lies now.
    var whole = CGRect.zero { didSet { if whole != oldValue { needsLayout = true }; look() } }
    private(set) var picture = CGRect.zero
    /// The paused picture drawn finer, from the footage itself, while it is seen from close.
    private let fine = CALayer()
    /// What is drawn over the picture: the frame of the selected thing, lines it snaps to, safe zones.
    let marks = CALayer()
    private let zone = CAShapeLayer(), frameLine = CAShapeLayer(), snapLine = CAShapeLayer(), dots = CAShapeLayer()
    /// The color under the mouse while one is being picked.
    private let drop = CAShapeLayer()
    /// A line that is only a help (where a shape will close).
    private let soft = CAShapeLayer()
    /// Lines to compose by, their dark edge, and what is out of another shape of the video.
    private let grid = CAShapeLayer(), gridEdge = CAShapeLayer(), outside = CAShapeLayer()

    init(_ s: Session, _ lens: Lens?) {
        self.s = s
        self.lens = lens ?? Lens()
        zooms = lens != nil
        super.init(frame: .zero)
        wantsLayer = true
        layer!.masksToBounds = true
        s.stage.ticks.append { [weak self] _ in self?.needsMarks(); self?.finer() }
        s.stage.changes.append { [weak self] in self?.finer() }
        setAccessibilityElement(true)
        setAccessibilityLabel(L("Picture", "Obraz"))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        for d in s.stage.deck { layer!.insertSublayer(d.layer, at: 0) }
        if marks.superlayer == nil {
            layer!.addSublayer(marks)
            marks.masksToBounds = true
            fine.actions = ["contents": NSNull(), "hidden": NSNull(), "position": NSNull(), "bounds": NSNull()]
            fine.isHidden = true
            layer!.insertSublayer(fine, below: marks)
            for l in [outside, gridEdge, grid, zone, soft, frameLine, snapLine, dots, drop] { l.fillColor = nil; l.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull()]; marks.addSublayer(l) }
            zone.fillRule = .evenOdd
            frameLine.lineWidth = 1.5
            snapLine.lineWidth = 1
            drop.lineWidth = 3
            soft.lineWidth = 1.2
            outside.fillRule = .evenOdd
            outside.fillColor = CGColor(gray: 0, alpha: 0.55)
            (grid.lineWidth, gridEdge.lineWidth) = (1, 2.5)
            (grid.strokeColor, gridEdge.strokeColor) = (CGColor(gray: 1, alpha: 0.75), CGColor(gray: 0, alpha: 0.35))
            soft.lineDashPattern = [5, 4]
        }
        listen()
        needsLayout = true
    }
    override func layout() {
        super.layout()
        look()
    }

    // MARK: Closer

    private let zooms: Bool
    /// The picture where the lens has it.
    private func look() {
        lens.put(whole, in: bounds, Double(canvas.width) / Double(window?.backingScaleFactor ?? 2))
        let was = picture
        picture = zooms ? lens.rect() : whole
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for d in s.stage.deck where d.layer.superlayer === layer { d.layer.frame = picture }
        fine.frame = picture
        marks.frame = bounds
        CATransaction.commit()
        needsMarks()
        if was != picture { window?.invalidateCursorRects(for: self); finer() }
    }
    private func change(_ go: () -> Void) {
        guard zooms else { return }
        go()
        look()
    }

    override func magnify(with e: NSEvent) { change { lens.by(1 + Double(e.magnification), at: convert(e.locationInWindow, from: nil)) } }
    override func smartMagnify(with e: NSEvent) { change { lens.isWhole ? lens.zoom(to: 2, at: convert(e.locationInWindow, from: nil)) : lens.reset() } }
    override func scrollWheel(with e: NSEvent) {
        guard zooms else { return super.scrollWheel(with: e) }
        let dy = Double(e.scrollingDeltaY), at = convert(SelfDrive.wheelAt ?? e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option) || !e.hasPreciseScrollingDeltas {
            // a mouse with a wheel has nothing else to do here, so it goes closer without a key too
            change { lens.by(pow(1.01, (e.hasPreciseScrollingDeltas ? 1 : 12) * dy), at: at) }
        } else { change { lens.move(Double(e.scrollingDeltaX), dy) } }
    }

    /// The space bar held over the picture seen from close: the mouse moves the picture. Let go without moving it, it
    /// plays as always.
    private var space = false, moved = false, panning: CGPoint?
    nonisolated(unsafe) private var keys: Any?
    private func listen() {
        guard zooms, keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            nonisolated(unsafe) let e = e
            let mine = MainActor.assumeIsolated { self?.took(e) ?? false }
            return mine ? nil : e
        }
    }
    private func took(_ e: NSEvent) -> Bool {
        guard e.keyCode == 49, let w = window, e.window === w else { return false }
        if e.type == .keyUp {
            guard space else { return false }
            space = false
            panning = nil
            NSCursor.arrow.set()
            if !moved { s.stage.toggle() }
            return true
        }
        if space { return true }
        guard !lens.isWhole, !Keys.typing, !s.stage.playing, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              bounds.contains(convert(SelfDrive.wheelAt ?? w.mouseLocationOutsideOfEventStream, from: nil)), Desk.shared.session === s, !s.isCovered else { return false }
        (space, moved) = (true, false)
        NSCursor.openHand.set()
        return true
    }
    deinit { if let keys { NSEvent.removeMonitor(keys) } }

    private func pan(_ e: NSEvent) -> Bool {
        guard let from = panning else { return false }
        let m = convert(e.locationInWindow, from: nil)
        moved = true
        change { lens.move(m.x - from.x, m.y - from.y) }
        panning = m
        return true
    }
    // the wheel pressed down moves the picture too, as in DaVinci
    override func otherMouseDown(with e: NSEvent) { if zooms, !lens.isWhole { panning = convert(e.locationInWindow, from: nil); NSCursor.closedHand.set() } }
    override func otherMouseDragged(with e: NSEvent) { _ = pan(e) }
    override func otherMouseUp(with e: NSEvent) { panning = nil; NSCursor.arrow.set() }

    private var drawing: Task<Void, Never>?, shown = 0
    /// The player plays the video at its own size and heavy footage from a light copy. Seen from close and paused, the
    /// frame is drawn once more from the footage, as big as it is seen.
    private func finer() {
        shown += 1
        let n = shown
        fine.isHidden = true
        drawing?.cancel()
        let side = min(picture.width, picture.height) * (window?.backingScaleFactor ?? 2), usual = min(canvas.width, canvas.height)
        guard zooms, !lens.isWhole, side > usual * 0.9, !s.stage.playing, held == nil, window != nil else { return }
        drawing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self else { return }
            await self.s.stage.settled()
            guard !Task.isCancelled, let i = await self.s.stage.fine(side: min(2160, Double(side))), !Task.isCancelled, n == self.shown, !self.s.stage.playing else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.fine.contents = i
            self.fine.isHidden = false
            CATransaction.commit()
        }
    }
    /// For the walk-through tests.
    var isFine: Bool { !fine.isHidden }

    // MARK: What lies where

    enum Thing: Equatable { case captions, layer(UUID), clip(UUID), stack(UUID) }
    /// A thing's place in the picture, in parts of its width and height, from the middle.
    struct Place { var x: Double, y: Double, w: Double, h: Double, turn: Double }

    private var canvas: CGSize { Stage.size(s.p.canvas) }
    private func place(_ t: Thing) -> Place? {
        let now = s.stage.time, p = s.p, A = p.canvas.aspect
        switch t {
        case .captions:
            guard let c = s.captions, c.disabled != true, let i = CaptionRenderer.shared.overlay(c, at: now, canvas: canvas), !i.extent.isEmpty, !i.extent.isInfinite else { return nil }
            let e = i.extent
            return Place(x: Double(e.midX / canvas.width) - 0.5, y: 0.5 - Double(e.midY / canvas.height), w: Double(e.width / canvas.width), h: Double(e.height / canvas.height), turn: 0)
        case .layer(let id):
            guard let o = p.overlays.first(where: { $0.id == id }), now >= o.start - 0.001, now < o.end, !o.isOff, !o.isAdjustment else { return nil }
            // (a clip is where its tracking, stabilizing and pivot put it, on every track)
            if o.clip != nil || o.transform.anchored || o.keys.contains(where: \.transform.anchored), let b = s.sight(id, whole: true)?.box(aspect: A) { return Place(x: b.x, y: b.y, w: b.w, h: b.h, turn: b.turn) }
            let tr = OverlayStore.shared.shown(o, at: now), b = OverlayRenderer.shared.baseSize(o, canvas: canvas, canvasAspect: A)
            return Place(x: tr.x, y: tr.y, w: Double(b.width / canvas.width) * tr.scale * tr.stretchX, h: Double(b.height / canvas.height) * tr.scale * tr.stretchY, turn: tr.rotation)
        case .stack(let id):
            // (all that is in it is one picture as big as the video)
            guard let t = p.stack(named: id).flatMap(p.stackTime), now >= t.start - 0.001, now < t.end, let tr = p.looks([id], at: now).first?.transform else { return nil }
            return Place(x: tr.x, y: tr.y, w: tr.scale * tr.stretchX, h: tr.scale * tr.stretchY, turn: tr.rotation)
        case .clip(let id):
            guard let (c, start) = p.clip(at: now), c.id == id, !c.isGap else { return nil }
            // (what holds the picture still or in the middle moves its frame too, and so does a pivot)
            if let b = s.sight(id, whole: true)?.box(aspect: A) { return Place(x: b.x, y: b.y, w: b.w, h: b.h, turn: b.turn) }
            let tr = c.look(atSource: c.retime.source(atLocal: now - start)).transform, b = c.baseFraction(canvasAspect: A)
            return Place(x: tr.x, y: tr.y, w: Double(b.width) * tr.scale * tr.stretchX, h: Double(b.height) * tr.scale * tr.stretchY, turn: tr.rotation)
        }
    }
    /// Only the part that a crop leaves.
    private func seen(_ t: Thing) -> Place? {
        guard var q = place(t) else { return nil }
        let id: UUID? = switch t { case .captions: nil; case .layer(let i), .clip(let i), .stack(let i): i }
        guard let id, let c = s.p.looks([id], at: s.stage.time).first?.crop, !c.keepsAll, c.kind != .curve, !(c.kind == .ellipse && c.invert) else { return q }
        let b = CropBox(c, aspect: aspect(q)), A = Double(picture.width / picture.height)
        let x = ((b.x0 + b.x1) / 2 - 0.5) * q.w * A, y = ((b.y0 + b.y1) / 2 - 0.5) * q.h
        q.x += (x * cos(q.turn) - y * sin(q.turn)) / A
        q.y += x * sin(q.turn) + y * cos(q.turn)
        q.w *= b.x1 - b.x0
        q.h *= b.y1 - b.y0
        return q
    }
    private func aspect(_ q: Place) -> Double { q.w * Double(picture.width) / max(1, q.h * Double(picture.height)) }
    private func corners(_ q: Place) -> [CGPoint] {
        let w = picture.width, h = picture.height, c = CGPoint(x: picture.minX + (0.5 + q.x) * w, y: picture.minY + (0.5 + q.y) * h)
        return [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { a, b in
            let x = a * q.w / 2 * w, y = b * q.h / 2 * h
            return CGPoint(x: c.x + x * cos(q.turn) - y * sin(q.turn), y: c.y + x * sin(q.turn) + y * cos(q.turn))
        }
    }
    /// Where it can be taken to be resized: its corners, and where they are far outside, the corners of what is seen of it.
    private func grips(_ q: Place) -> [CGPoint] {
        let k = corners(q)
        guard abs(q.turn) < 0.001 else { return k }
        let all = CGRect(x: k[0].x, y: k[0].y, width: k[2].x - k[0].x, height: k[2].y - k[0].y), r = all.intersection(picture)
        return r.isNull || bounds.insetBy(dx: 9, dy: 9).contains(all) ? k : [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }
    private func covers(_ t: Thing, _ m: CGPoint, margin: CGFloat = 0) -> Bool {
        guard let q = seen(t) else { return false }
        let w = picture.width, h = picture.height, dx = m.x - picture.minX - (0.5 + q.x) * w, dy = m.y - picture.minY - (0.5 + q.y) * h
        let x = dx * cos(-q.turn) - dy * sin(-q.turn), y = dx * sin(-q.turn) + dy * cos(-q.turn)
        return abs(x) <= q.w * w / 2 + margin && abs(y) <= q.h * h / 2 + margin
    }
    /// What the person sees at this point, from the top.
    private func thing(at m: CGPoint) -> Thing? {
        if covers(.captions, m, margin: 4) { return .captions }
        let now = s.stage.time
        let shut = s.p.tracks == nil ? [] : s.p.locked
        let over = s.p.overlays.filter { now >= $0.start && now < $0.end && !$0.isOff && !$0.isAdjustment && !shut.contains($0.id) }
            .sorted { a, b in a.isText != b.isText ? a.isText : (a.track ?? 0) < (b.track ?? 0) }
        if let o = over.first(where: { covers(.layer($0.id), m, margin: $0.isText ? 4 : 0) }) { return .layer(o.id) }
        return s.p.clip(at: now).flatMap { $0.clip.isGap || shut.contains($0.clip.id) ? nil : .clip($0.clip.id) }
    }
    /// The one selected thing that is in the picture now.
    var chosen: Thing? {
        guard !s.stage.playing, s.picked.count == 1, let id = s.picked.first else { return nil }
        if s.p.overlays.contains(where: { $0.id == id }) { return .layer(id) }
        if s.p.clips.contains(where: { $0.id == id }) { return .clip(id) }
        if s.captions?.cues.contains(where: { $0.id == id }) == true { return .captions }
        if s.p.stack(named: id) != nil { return .stack(id) }
        return nil
    }

    // MARK: Drawing

    private var asked = false
    func needsMarks() {
        guard !asked else { return }
        asked = true
        DispatchQueue.main.async { [weak self] in self?.asked = false; self?.draw() }
    }
    private func draw() {
        guard window != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            frameLine.strokeColor = Ink.nsLime.cgColor
            dots.fillColor = Ink.nsLime.cgColor
            soft.strokeColor = Ink.nsLime.withAlphaComponent(0.75).cgColor
            snapLine.strokeColor = Ink.nsWarn.cgColor
            zone.fillColor = NSColor(srgbRed: 1, green: 0.35, blue: 0.2, alpha: 0.28).cgColor
        }
        (drop.path, soft.path) = (nil, nil)
        if let hand { drawHand(hand) } else if mode != nil { drawMode() } else if let t = chosen, let q = seen(t) {
            let k = grips(q), p = CGMutablePath(), d = CGMutablePath()
            p.addLines(between: k)
            p.closeSubpath()
            for c in k { d.addEllipse(in: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)) }
            frameLine.path = p
            dots.path = t == .captions && s.captions?.style.stacked == true ? nil : d
        } else { frameLine.path = nil; dots.path = nil }
        drop.isHidden = drop.path == nil
        let l = CGMutablePath()
        if let x = snapX { let v = picture.minX + x * picture.width; l.move(to: CGPoint(x: v, y: picture.minY)); l.addLine(to: CGPoint(x: v, y: picture.maxY)) }
        if let y = snapY { let v = picture.minY + y * picture.height; l.move(to: CGPoint(x: picture.minX, y: v)); l.addLine(to: CGPoint(x: picture.maxX, y: v)) }
        snapLine.path = l
        let g = Session.grids, inside = g.frame.rect(in: picture.size)?.offsetBy(dx: picture.minX, dy: picture.minY), lines = CGMutablePath(), dark = CGMutablePath()
        if let inside { dark.addRect(picture); dark.addRect(inside); lines.addRect(inside) }
        for x in g.lines { lines.addPath(x.path(in: inside ?? picture).cgPath) }
        (outside.path, grid.path, gridEdge.path) = (dark, lines, lines)
        if s.guides, let r = free {
            let p = CGMutablePath()
            p.addRect(picture)
            p.addRoundedRect(in: r, cornerWidth: 6, cornerHeight: 6)
            zone.path = p
        } else { zone.path = nil }
    }
    /// What neither Instagram nor TikTok covers.
    private var free: CGRect? {
        guard let a = SafeZone.reels.rect(in: picture.size), let b = SafeZone.tiktok.rect(in: picture.size) else { return nil }
        return a.intersection(b).offsetBy(dx: picture.minX, dy: picture.minY)
    }

    // MARK: The mouse

    private struct Held { var thing: Thing; var scales: Bool; var from: CGPoint; var was: Place; var mid: Place; var project: Project; var moved = false }
    private var held: Held?
    /// What lies in front of the picked thing where the mouse went down.
    private var inFront: Thing?
    private var snapX: Double?, snapY: Double?

    override func mouseDown(with e: NSEvent) {
        (window as? MainWindow)?.endTyping()
        let m = convert(e.locationInWindow, from: nil)
        if space { panning = m; NSCursor.closedHand.set(); return }
        if let h = hand, h.down(m, in: picture, press(e)) { inHand = h; return handMoved() }
        if mode != nil { return modeDown(m) }
        if e.clickCount == 2, zooms, !lens.isWhole { change { lens.reset() }; return }
        s.stage.pause()
        s.dropPreview()
        inFront = nil
        if let t = chosen, let q = seen(t), let mid = place(t), grips(q).contains(where: { hypot($0.x - m.x, $0.y - m.y) < 9 }) {
            held = Held(thing: t, scales: true, from: m, was: q, mid: mid, project: s.p)
            return
        }
        guard picture.contains(m) || chosen.map({ covers($0, m) }) == true else { s.picked = []; return }
        let before = chosen, front = thing(at: m)
        // what is picked keeps the mouse even where another picture lies over it. A click alone takes the one in front.
        var keeps = false
        if let b = before, b != .captions, covers(b, m) {
            switch front {
            case .captions: break
            case .layer(let id): keeps = b == front || !(s.p.overlays.first { $0.id == id }?.isText ?? false) || s.p.overlays.contains { b == .layer($0.id) && $0.isText }
            default: keeps = true
            }
        }
        inFront = keeps && front != before ? front : nil
        guard var t = keeps ? before : front else { s.picked = []; return }
        // (a part of a closed Stack is the Stack)
        if case .layer(let id) = t, let x = s.p.folded([id], open: s.openStacks).first, x != id { t = .stack(x) }
        if case .clip(let id) = t, let x = s.p.folded([id], open: s.openStacks).first, x != id { t = .stack(x) }
        switch t {
        case .captions: if let q = s.captions?.cue(at: s.stage.time) { s.tab = .captions; s.picked = [q.id] }
        case .layer(let id), .clip(let id), .stack(let id): s.picked = [id]
        }
        // the video itself only moves when it was picked before, so a click never shifts it
        if case .clip = t, before != t { return }
        if case .stack = t, before != t { return }
        if let q = seen(t), let mid = place(t) { held = Held(thing: t, scales: false, from: m, was: q, mid: mid, project: s.p) }
    }

    override func mouseDragged(with e: NSEvent) {
        if pan(e) { return }
        if let h = inHand { h.dragged(convert(e.locationInWindow, from: nil), in: picture, press(e)); return handMoved() }
        if mode != nil { return modeDragged(convert(e.locationInWindow, from: nil), exact: e.modifierFlags.contains(.command)) }
        guard var h = held else { return }
        let m = convert(e.locationInWindow, from: nil)
        if !h.moved, hypot(m.x - h.from.x, m.y - h.from.y) < 3 { return }
        h.moved = true
        held = h
        (snapX, snapY) = (nil, nil)
        if h.scales {
            let c = CGPoint(x: picture.minX + (0.5 + h.mid.x) * picture.width, y: picture.minY + (0.5 + h.mid.y) * picture.height)
            let k = max(0.05, hypot(m.x - c.x, m.y - c.y) / max(1, hypot(h.from.x - c.x, h.from.y - c.y)))
            apply(h.thing, 0, 0, Double(k))
        } else {
            var x = h.was.x + (m.x - h.from.x) / picture.width, y = h.was.y + (m.y - h.from.y) / picture.height
            if !e.modifierFlags.contains(.command) { (x, y) = snapped(h, x, y) }
            if e.modifierFlags.contains(.shift) { if abs(x - h.was.x) * picture.width > abs(y - h.was.y) * picture.height { y = h.was.y; snapY = nil } else { x = h.was.x; snapX = nil } }
            apply(h.thing, x - h.was.x, y - h.was.y, 1)
        }
        needsMarks()
    }
    override func mouseUp(with e: NSEvent) {
        if panning != nil { panning = nil; if space { NSCursor.openHand.set() }; return }
        if let h = inHand { inHand = nil; h.up(convert(e.locationInWindow, from: nil), in: picture, press(e)); return handMoved() }
        if mode != nil { return modeUp() }
        defer { held = nil; inFront = nil; snapX = nil; snapY = nil; needsMarks(); finer() }
        if held?.moved == false, let u = inFront {
            switch u { case .captions: break; case .layer(let id), .clip(let id), .stack(let id): s.picked = [id] }
        }
        guard let h = held, h.moved else { return }
        s.keepPreview(h.scales ? L("Size", "Velikost") : L("Move in the picture", "Posunout v obraze"), still: true)
    }

    /// The middle, the edges of the picture and the safe zone hold a thing that comes near.
    private func snapped(_ h: Held, _ x: Double, _ y: Double) -> (Double, Double) {
        var (x, y) = (x, y)
        let r = picture, nx = 7 / Double(r.width), ny = 7 / Double(r.height)
        func near(_ v: Double, _ half: Double, _ n: Double, _ zone: (Double, Double)?) -> (Double, Double)? {
            var all: [(Double, Double)] = [(0, 0.5), (half - 0.5, 0), (0.5 - half, 1)]
            if s.guides, let zone { all += [(zone.0 - 0.5 + half, zone.0), (zone.1 - 0.5 - half, zone.1)] }
            return all.min { abs($0.0 - v) < abs($1.0 - v) }.flatMap { abs($0.0 - v) < n ? $0 : nil }
        }
        var across: (Double, Double)?, down: (Double, Double)?
        if let f = free {
            across = (Double((f.minX - r.minX) / r.width), Double((f.maxX - r.minX) / r.width))
            down = (Double((f.minY - r.minY) / r.height), Double((f.maxY - r.minY) / r.height))
        }
        if let s = near(x, h.was.w / 2, nx, across) { x = s.0; snapX = s.1 }
        if let s = near(y, h.was.h / 2, ny, down) { y = s.0; snapY = s.1 }
        return (x, y)
    }

    private func apply(_ t: Thing, _ dx: Double, _ dy: Double, _ k: Double) {
        let track = min(s.track, max(0, s.p.captionTracks.count - 1)), now = s.stage.time
        func moved(_ tr: ClipTransform) -> ClipTransform { var n = tr; n.x += dx; n.y += dy; n.scale = min(20, max(0.02, tr.scale * k)); return n }
        s.preview(still: true) { p in
            switch t {
            case .captions:
                guard p.captionTracks.indices.contains(track) else { return }
                p.captionTracks[track].style.x = min(0.5, max(-0.5, p.captionTracks[track].style.x + dx))
                p.captionTracks[track].style.y = min(0.97, max(0.03, p.captionTracks[track].style.y + dy))
                p.captionTracks[track].style.size = min(0.3, max(0.015, p.captionTracks[track].style.size * k))
            case .layer(let id):
                let pin = OverlayStore.shared.pinPath(id), A = p.canvas.aspect
                p.eachLook([id], at: now) { l in
                    // (what it sticks to moves it too: only its own part of the way is changed)
                    if let pin { l.transform = pin.remove(from: moved(pin.apply(l.transform, at: now, aspect: A)), at: now, aspect: A) } else { l.transform = moved(l.transform) }
                }
            case .clip(let id), .stack(let id):
                p.eachLook([id], at: now) { $0.transform = moved($0.transform) }
            }
        }
    }

    // MARK: A hand of its own (PictureHand.swift)

    private var modeHand: PictureHand?, inHand: PictureHand?
    private lazy var areaHand = AreaHand(s: s)
    private lazy var censorHand = CensorHand(s: s)
    private var hand: PictureHand? { modeHand ?? inHand ?? (CensorHand.shown(s) != nil ? censorHand : s.shownArea == nil ? nil : areaHand) }
    private func press(_ e: NSEvent) -> Press { Press(clicks: e.clickCount, shift: e.modifierFlags.contains(.shift), exact: e.modifierFlags.contains(.command)) }
    private func handMoved() { window?.invalidateCursorRects(for: self); needsMarks() }
    private func drawHand(_ h: PictureHand) {
        let k = h.marks(in: picture)
        (frameLine.path, dots.path, soft.path, snapX, snapY) = (k.line, k.dots, k.dashes, k.x, k.y)
    }

    override func resetCursorRects() {
        if let hand { for (r, c) in hand.cursors(in: picture) { let q = r.intersection(bounds); if !q.isNull, !q.isEmpty { addCursorRect(q, cursor: c) } }; return }
        guard case .crop = mode, let b = box else { return addCursorRect(picture, cursor: picksColor ? .crosshair : .arrow) }
        addCursorRect(bounds, cursor: .arrow)
        guard abs(b.place.turn) < 0.01 else { return }
        let r = frame(b).insetBy(dx: 8, dy: 8)
        if !r.isEmpty { addCursorRect(r.intersection(bounds), cursor: .openHand) }
        for (n, g) in cropGrips(b).enumerated() {
            let (ex, ey) = Self.edges[n]
            addCursorRect(CGRect(x: g.x - 9, y: g.y - 9, width: 18, height: 18).intersection(bounds), cursor: ey == 0 ? .resizeLeftRight : ex == 0 ? .resizeUpDown : .crosshair)
        }
    }

    // MARK: A crop and a color, straight in the picture

    /// The mouse crops or picks a color instead of moving things.
    var mode: Session.InPicture? {
        didSet {
            guard mode != oldValue else { return }
            (held, pull, pixels, inHand) = (nil, nil, nil, nil)
            modeHand = s.makeHand()
            window?.invalidateCursorRects(for: self)
            needsMarks()
            finer()
            guard picksColor else { return }
            Task {
                await s.stage.settled()
                if let i = await s.stage.picture(side: 1080), picksColor { pixels = Pixels(i) }
            }
        }
    }
    private var picksColor: Bool { if case .color = mode { true } else { false } }
    private var pixels: Pixels?, under: CGPoint?
    private var pull: (ex: Int, ey: Int, was: CropBox, from: CGPoint, off: CGPoint, moved: Bool)?
    private static let edges = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]

    private struct Box { var place: Place; var crop: CropRect; var box: CropBox }
    private var box: Box? {
        guard case .crop(let id) = mode, let l = s.p.looks([id], at: s.stage.time).first, let q = place(s.p.clips.contains { $0.id == id } ? .clip(id) : s.p.stack(named: id) != nil ? .stack(id) : .layer(id)) else { return nil }
        let c = l.crop ?? CropRect()
        return Box(place: q, crop: c, box: CropBox(c, aspect: aspect(q)))
    }
    /// Between a point of the player and a place in the whole picture of the clip (0 to 1).
    private func point(_ q: Place, _ u: Double, _ v: Double) -> CGPoint {
        let x = (u - 0.5) * q.w * picture.width, y = (v - 0.5) * q.h * picture.height
        return CGPoint(x: picture.midX + q.x * picture.width + x * cos(q.turn) - y * sin(q.turn), y: picture.midY + q.y * picture.height + x * sin(q.turn) + y * cos(q.turn))
    }
    private func local(_ q: Place, _ m: CGPoint) -> CGPoint {
        let dx = m.x - picture.midX - q.x * picture.width, dy = m.y - picture.midY - q.y * picture.height
        return CGPoint(x: (dx * cos(q.turn) + dy * sin(q.turn)) / max(1, q.w * picture.width) + 0.5, y: (dy * cos(q.turn) - dx * sin(q.turn)) / max(1, q.h * picture.height) + 0.5)
    }
    private func frame(_ b: Box) -> CGRect {
        let a = point(b.place, b.box.x0, b.box.y0), z = point(b.place, b.box.x1, b.box.y1)
        return CGRect(x: a.x, y: a.y, width: z.x - a.x, height: z.y - a.y)
    }
    /// The eight places to take it by. Where an edge is outside of what is seen they wait at the border.
    private func cropGrips(_ b: Box) -> [CGPoint] {
        guard abs(b.place.turn) < 0.01 else {
            return Self.edges.map { ex, ey in point(b.place, ex < 0 ? b.box.x0 : ex > 0 ? b.box.x1 : (b.box.x0 + b.box.x1) / 2, ey < 0 ? b.box.y0 : ey > 0 ? b.box.y1 : (b.box.y0 + b.box.y1) / 2) }
        }
        let r = frame(b).intersection(picture.intersection(bounds.insetBy(dx: 6, dy: 6)))
        guard !r.isNull else { return [] }
        return Self.edges.map { ex, ey in CGPoint(x: ex < 0 ? r.minX : ex > 0 ? r.maxX : r.midX, y: ey < 0 ? r.minY : ey > 0 ? r.maxY : r.midY) }
    }

    private func drawMode() {
        (frameLine.path, dots.path) = (nil, nil)
        if picksColor {
            guard let m = under, picture.contains(m), let c = pixels?.color(Double((m.x - picture.minX) / picture.width), Double((m.y - picture.minY) / picture.height)) else { return }
            // beside the mouse, not under it
            let r = CGRect(x: m.x + 14, y: m.y - 46, width: 32, height: 32)
            drop.path = CGPath(ellipseIn: r, transform: nil)
            drop.fillColor = CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
            drop.strokeColor = .white
            return
        }
        guard let b = box else { return }
        let line = CGMutablePath(), d = CGMutablePath(), g = cropGrips(b)
        let k = [(b.box.x0, b.box.y0), (b.box.x1, b.box.y0), (b.box.x1, b.box.y1), (b.box.x0, b.box.y1)].map { point(b.place, $0.0, $0.1) }
        line.addLines(between: k)
        line.closeSubpath()
        if b.crop.kind == .ellipse {
            let n = 72, cx = (b.box.x0 + b.box.x1) / 2, cy = (b.box.y0 + b.box.y1) / 2, rx = (b.box.x1 - b.box.x0) / 2, ry = (b.box.y1 - b.box.y0) / 2
            line.addLines(between: (0..<n).map { i in let a = Double(i) / Double(n) * 2 * .pi; return point(b.place, cx + rx * cos(a), cy + ry * sin(a)) })
            line.closeSubpath()
        }
        frameLine.path = line
        for (n, c) in g.enumerated() {
            // a dot at a corner, a bar at an edge
            let (ex, ey) = Self.edges[n], w = ex == 0 ? 22.0 : 9.0, h = ey == 0 ? 22.0 : 9.0
            let bar = CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil)
            d.addPath(bar, transform: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: b.place.turn))
        }
        dots.path = d
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { guard picksColor else { return }; under = convert(e.locationInWindow, from: nil); needsMarks() }
    override func mouseExited(with e: NSEvent) { if under != nil { under = nil; needsMarks() } }

    private func modeDown(_ m: CGPoint) {
        if picksColor {
            guard let id = mode?.id, picture.contains(m), let c = pixels?.color(Double((m.x - picture.minX) / picture.width), Double((m.y - picture.minY) / picture.height)) else { return }
            s.inPicture = nil
            s.key(c, on: [id])
            return
        }
        guard let b = box else { s.inPicture = nil; return }
        let g = cropGrips(b)
        if let n = g.indices.min(by: { hypot(g[$0].x - m.x, g[$0].y - m.y) < hypot(g[$1].x - m.x, g[$1].y - m.y) }), hypot(g[n].x - m.x, g[n].y - m.y) < 13 {
            let (ex, ey) = Self.edges[n]
            pull = (ex, ey, b.box, m, CGPoint(x: g[n].x - m.x, y: g[n].y - m.y), false)
            return
        }
        let q = local(b.place, m)
        if q.x > b.box.x0, q.x < b.box.x1, q.y > b.box.y0, q.y < b.box.y1 { pull = (0, 0, b.box, m, .zero, false) } else { s.inPicture = nil }
    }
    private func modeDragged(_ m: CGPoint, exact: Bool) {
        if picksColor { under = m; return needsMarks() }
        guard var h = pull, let b = box, case .crop(let id) = mode else { return }
        if !h.moved, hypot(m.x - h.from.x, m.y - h.from.y) < 2 { return }
        h.moved = true
        pull = h
        let free = b.crop.kind == .ellipse, a = local(b.place, h.from), z = local(b.place, m)
        var new: CropBox
        if h.ex == 0, h.ey == 0 { new = h.was.moved(z.x - a.x, z.y - a.y, free: free) } else {
            var t = local(b.place, CGPoint(x: m.x + h.off.x, y: m.y + h.off.y))
            if !exact {
                // the edges of the footage hold it
                let nx = 6 / max(1, b.place.w * picture.width), ny = 6 / max(1, b.place.h * picture.height)
                for e in [0.0, 1] { if abs(t.x - e) < nx { t.x = e }; if abs(t.y - e) < ny { t.y = e } }
            }
            new = h.was.pulled(h.ex, h.ey, to: t.x, t.y, free: free)
        }
        s.preview(still: true) { [now = s.stage.time] q in q.eachLook([id], at: now) { l in var c = l.crop ?? CropRect(); new.put(&c); l.crop = c.isEmpty ? nil : c } }
        needsMarks()
    }
    private func modeUp() {
        defer { pull = nil; window?.invalidateCursorRects(for: self); needsMarks() }
        if pull?.moved == true { s.keepPreview(Tool.crop.name, still: true) }
    }
}
