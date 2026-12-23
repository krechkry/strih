import AVFoundation
import SwiftUI
@testable import Bombocut

/// The player's picture. Texts, captions, layers and the selected clip can be moved and resized in it with the mouse.
struct StageHost: NSViewRepresentable {
    let s: Session, picture: CGRect
    func makeNSView(context: Context) -> StageView { StageView(s) }
    func updateNSView(_ v: StageView, context: Context) {
        _ = (s.picked, s.p, s.guides, s.track, s.tab)
        v.picture = picture
        v.needsMarks()
    }
}

final class StageView: NSView {
    let s: Session
    var picture = CGRect.zero { didSet { if picture != oldValue { needsLayout = true } } }
    /// What is drawn over the picture: the frame of the selected thing, lines it snaps to, safe zones.
    let marks = CALayer()
    private let zone = CAShapeLayer(), frameLine = CAShapeLayer(), snapLine = CAShapeLayer(), dots = CAShapeLayer()

    init(_ s: Session) {
        self.s = s
        super.init(frame: .zero)
        wantsLayer = true
        s.stage.ticks.append { [weak self] _ in self?.needsMarks() }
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
            for l in [zone, frameLine, snapLine, dots] { l.fillColor = nil; l.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull()]; marks.addSublayer(l) }
            zone.fillRule = .evenOdd
            frameLine.lineWidth = 1.5
            snapLine.lineWidth = 1
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for d in s.stage.deck where d.layer.superlayer === layer { d.layer.frame = picture }
        marks.frame = bounds
        CATransaction.commit()
        needsMarks()
    }

    // MARK: What lies where

    enum Thing: Equatable { case captions, layer(UUID), clip(UUID) }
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
            let tr = OverlayStore.shared.shown(o, at: now), b = OverlayRenderer.shared.baseSize(o, canvas: canvas, canvasAspect: A)
            return Place(x: tr.x, y: tr.y, w: Double(b.width / canvas.width) * tr.scale * tr.stretchX, h: Double(b.height / canvas.height) * tr.scale * tr.stretchY, turn: tr.rotation)
        case .clip(let id):
            guard let (c, start) = p.clip(at: now), c.id == id, !c.isGap else { return nil }
            let tr = c.look(atSource: c.retime.source(atLocal: now - start)).transform, b = c.baseFraction(canvasAspect: A)
            return Place(x: tr.x, y: tr.y, w: Double(b.width) * tr.scale * tr.stretchX, h: Double(b.height) * tr.scale * tr.stretchY, turn: tr.rotation)
        }
    }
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
        guard let q = place(t) else { return false }
        let w = picture.width, h = picture.height, dx = m.x - picture.minX - (0.5 + q.x) * w, dy = m.y - picture.minY - (0.5 + q.y) * h
        let x = dx * cos(-q.turn) - dy * sin(-q.turn), y = dx * sin(-q.turn) + dy * cos(-q.turn)
        return abs(x) <= q.w * w / 2 + margin && abs(y) <= q.h * h / 2 + margin
    }
    /// What the person sees at this point, from the top.
    private func thing(at m: CGPoint) -> Thing? {
        if covers(.captions, m, margin: 4) { return .captions }
        let now = s.stage.time
        let over = s.p.overlays.filter { now >= $0.start && now < $0.end && !$0.isOff && !$0.isAdjustment }
            .sorted { a, b in a.isText != b.isText ? a.isText : (a.track ?? 0) < (b.track ?? 0) }
        if let o = over.first(where: { covers(.layer($0.id), m, margin: $0.isText ? 4 : 0) }) { return .layer(o.id) }
        return s.p.clip(at: now).flatMap { $0.clip.isGap ? nil : .clip($0.clip.id) }
    }
    /// The one selected thing that is in the picture now.
    var chosen: Thing? {
        guard !s.stage.playing, s.picked.count == 1, let id = s.picked.first else { return nil }
        if s.p.overlays.contains(where: { $0.id == id }) { return .layer(id) }
        if s.p.clips.contains(where: { $0.id == id }) { return .clip(id) }
        if s.captions?.cues.contains(where: { $0.id == id }) == true { return .captions }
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
            snapLine.strokeColor = Ink.nsWarn.cgColor
            zone.fillColor = NSColor(srgbRed: 1, green: 0.35, blue: 0.2, alpha: 0.28).cgColor
        }
        if let t = chosen, let q = place(t) {
            let k = grips(q), p = CGMutablePath(), d = CGMutablePath()
            p.addLines(between: k)
            p.closeSubpath()
            for c in k { d.addEllipse(in: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)) }
            frameLine.path = p
            dots.path = t == .captions && s.captions?.style.stacked == true ? nil : d
        } else { frameLine.path = nil; dots.path = nil }
        let l = CGMutablePath()
        if let x = snapX { let v = picture.minX + x * picture.width; l.move(to: CGPoint(x: v, y: picture.minY)); l.addLine(to: CGPoint(x: v, y: picture.maxY)) }
        if let y = snapY { let v = picture.minY + y * picture.height; l.move(to: CGPoint(x: picture.minX, y: v)); l.addLine(to: CGPoint(x: picture.maxX, y: v)) }
        snapLine.path = l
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

    private struct Held { var thing: Thing; var scales: Bool; var from: CGPoint; var was: Place; var project: Project; var moved = false }
    private var held: Held?
    private var snapX: Double?, snapY: Double?

    override func mouseDown(with e: NSEvent) {
        (window as? MainWindow)?.endTyping()
        s.stage.pause()
        let m = convert(e.locationInWindow, from: nil)
        s.dropPreview()
        if let t = chosen, let q = place(t), grips(q).contains(where: { hypot($0.x - m.x, $0.y - m.y) < 9 }) {
            held = Held(thing: t, scales: true, from: m, was: q, project: s.p)
            return
        }
        guard picture.contains(m) || chosen.map({ covers($0, m) }) == true else { s.picked = []; return }
        let before = chosen
        // the picked layer or clip keeps the mouse even where something lies over it
        guard let t = before.flatMap({ if case .layer = $0, covers($0, m) { $0 } else { nil } }) ?? thing(at: m) else { s.picked = []; return }
        switch t {
        case .captions: if let q = s.captions?.cue(at: s.stage.time) { s.tab = .captions; s.picked = [q.id] }
        case .layer(let id), .clip(let id): s.picked = [id]
        }
        // the video itself only moves when it was picked before, so a click never shifts it
        if case .clip = t, before != t { return }
        if let q = place(t) { held = Held(thing: t, scales: false, from: m, was: q, project: s.p) }
    }

    override func mouseDragged(with e: NSEvent) {
        guard var h = held else { return }
        let m = convert(e.locationInWindow, from: nil)
        if !h.moved, hypot(m.x - h.from.x, m.y - h.from.y) < 3 { return }
        h.moved = true
        held = h
        (snapX, snapY) = (nil, nil)
        if h.scales {
            let c = CGPoint(x: picture.minX + (0.5 + h.was.x) * picture.width, y: picture.minY + (0.5 + h.was.y) * picture.height)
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
        defer { held = nil; snapX = nil; snapY = nil; needsMarks() }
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
        let track = min(s.track, max(0, s.p.captionTracks.count - 1))
        func moved(_ tr: ClipTransform) -> ClipTransform { var n = tr; n.x += dx; n.y += dy; n.scale = min(20, max(0.02, tr.scale * k)); return n }
        s.preview(still: true) { p in
            switch t {
            case .captions:
                guard p.captionTracks.indices.contains(track) else { return }
                p.captionTracks[track].style.x = min(0.5, max(-0.5, p.captionTracks[track].style.x + dx))
                p.captionTracks[track].style.y = min(0.97, max(0.03, p.captionTracks[track].style.y + dy))
                p.captionTracks[track].style.size = min(0.3, max(0.015, p.captionTracks[track].style.size * k))
            case .layer(let id):
                guard let i = p.overlays.firstIndex(where: { $0.id == id }) else { return }
                p.overlays[i].transform = moved(p.overlays[i].transform)
                for n in p.overlays[i].keys.indices { p.overlays[i].keys[n].transform = moved(p.overlays[i].keys[n].transform) }
            case .clip(let id):
                guard let i = p.index(id) else { return }
                p.clips[i].transform = moved(p.clips[i].transform)
                for n in p.clips[i].keyframes.indices { p.clips[i].keyframes[n].look.transform = moved(p.clips[i].keyframes[n].look.transform) }
            }
        }
    }

    override func resetCursorRects() { addCursorRect(picture, cursor: .arrow) }
}
