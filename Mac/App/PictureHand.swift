import AppKit
@testable import Bombocut

/// What the mouse does in the picture besides moving things: it marks what should be followed, draws a crop, moves the
/// area of an adjustment layer. The player's view only hands the mouse over and draws the lines.
@MainActor
protocol PictureHand: AnyObject {
    /// `m`: a point of the view, `r`: where the picture lies in it. False: this isn't for it.
    func down(_ m: CGPoint, in r: CGRect, _ e: Press) -> Bool
    func dragged(_ m: CGPoint, in r: CGRect, _ e: Press)
    func up(_ m: CGPoint, in r: CGRect, _ e: Press)
    func marks(in r: CGRect) -> HandMarks
    func cursors(in r: CGRect) -> [(CGRect, NSCursor)]
}
/// How the button was pressed.
struct Press { var clicks = 1, shift = false, exact = false }

struct HandMarks {
    var line = CGMutablePath(), dots = CGMutablePath(), dashes = CGMutablePath()
    /// Lines the thing just holds on to, in parts of the picture.
    var x: Double?, y: Double?
}

extension Session {
    /// The hand for what is open now.
    func makeHand() -> PictureHand? {
        switch inPicture {
        case .track: FollowHand(s: self)
        case .curve(let id): CurveHand(s: self, id: id)
        case .zoom(let id, let end): ZoomHand(s: self, id: id, end: end)
        default: nil
        }
    }
    /// An adjustment layer that works only in a drawn area: it is moved in the picture like anything else.
    var shownArea: Overlay? {
        guard !stage.playing, inPicture == nil, picked.count == 1, let o = p.overlays.first(where: { picked.contains($0.id) }), o.hasDrawnArea, !o.isOff,
              stage.time >= o.start - 0.001, stage.time < o.end, !p.locked.contains(o.id) else { return nil }
        return o
    }
    /// Where the picture of a clip lies in the video now.
    func sight(_ id: UUID, at t: Double? = nil, whole: Bool = false) -> Sight? {
        p.sight(id, at: t ?? stage.time, whole: whole, pin: OverlayStore.shared.pinPath(id)) { LookStore.shared.state($0.id) ?? OverlayStore.shared.clipState($0.id) ?? $0.lookState }
    }
}

extension CGRect {
    /// From parts of this rectangle to its points and back.
    func point(_ x: CGPoint) -> CGPoint { CGPoint(x: minX + x.x * width, y: minY + x.y * height) }
    func part(_ x: CGPoint) -> CGPoint { CGPoint(x: (x.x - minX) / max(1, width), y: (x.y - minY) / max(1, height)) }
    func points(_ r: CGRect) -> CGRect { CGRect(origin: point(r.origin), size: CGSize(width: r.width * width, height: r.height * height)) }
    func parts(_ r: CGRect) -> CGRect { let a = part(r.origin); return CGRect(x: a.x, y: a.y, width: r.width / max(1, width), height: r.height / max(1, height)) }
    /// The corners and the middles of the sides, clockwise from the top left. -1 the first edge, 1 the second one.
    static let edges = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]
    static func cursor(_ ex: Int, _ ey: Int) -> NSCursor {
        ey == 0 ? .frameResize(position: ex < 0 ? .left : .right, directions: .all) : ex == 0 ? .frameResize(position: ey < 0 ? .top : .bottom, directions: .all)
            : .frameResize(position: ey < 0 ? (ex < 0 ? .topLeft : .topRight) : (ex < 0 ? .bottomLeft : .bottomRight), directions: .all)
    }
}
extension CGMutablePath {
    func dot(_ c: CGPoint, _ r: CGFloat = 4.5) { addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
    /// The eight places to take a box by: dots at the corners, bars at the sides.
    func grips(_ at: [CGPoint], turn: Double = 0) {
        for (n, c) in at.enumerated() {
            let (ex, ey) = CGRect.edges[n], w = ex == 0 ? 18.0 : 9.0, h = ey == 0 ? 18.0 : 9.0
            addPath(CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil), transform: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: turn))
        }
    }
}

// MARK: - Marking what should be followed

@MainActor
final class FollowHand: PictureHand {
    let s: Session
    init(s: Session) { self.s = s }
    private var f: Follow? { s.follow }

    /// The box that is just being drawn, or an edge of the box (0, 0: all of it) in the hand. In points of the view.
    private enum Held { case new(from: CGPoint, to: CGPoint), pull(ex: Int, ey: Int, was: CGRect, from: CGPoint) }
    private var held: Held?

    private func grips(_ b: CGRect) -> [CGPoint] { CGRect.edges.map { ex, ey in CGPoint(x: b.midX + Double(ex) * b.width / 2, y: b.midY + Double(ey) * b.height / 2) } }

    func down(_ m: CGPoint, in r: CGRect, _ e: Press) -> Bool {
        guard let f, f.phase == .mark || f.phase == .adjust else { return true }
        if f.phase == .adjust, let b = f.box.map({ r.points($0) }) {
            let g = grips(b)
            if let n = g.indices.min(by: { g[$0].far(m) < g[$1].far(m) }), g[n].far(m) < 12 {
                held = .pull(ex: CGRect.edges[n].0, ey: CGRect.edges[n].1, was: b, from: m)
                return true
            }
            if b.contains(m) { held = .pull(ex: 0, ey: 0, was: b, from: m); return true }
        }
        guard r.contains(m) else { return true }
        held = .new(from: m, to: m)
        return true
    }
    func dragged(_ m: CGPoint, in r: CGRect, _ e: Press) {
        let m = CGPoint(x: min(max(m.x, r.minX), r.maxX), y: min(max(m.y, r.minY), r.maxY))
        switch held {
        case .new(let a, _): held = .new(from: a, to: m)
        case .pull(let ex, let ey, let was, let from):
            var b = was
            if ex == 0, ey == 0 {
                b.origin = CGPoint(x: min(max(was.minX + m.x - from.x, r.minX), r.maxX - was.width), y: min(max(was.minY + m.y - from.y, r.minY), r.maxY - was.height))
            } else {
                let x = [ex < 0 ? m.x : was.minX, ex > 0 ? m.x : was.maxX].sorted(), y = [ey < 0 ? m.y : was.minY, ey > 0 ? m.y : was.maxY].sorted()
                b = CGRect(x: x[0], y: y[0], width: max(12, x[1] - x[0]), height: max(12, y[1] - y[0]))
            }
            f?.box = r.parts(b)
        case nil: break
        }
    }
    func up(_ m: CGPoint, in r: CGRect, _ e: Press) {
        defer { held = nil }
        guard case .new(let a, let b) = held else { return }
        let tap = a.far(b) < 5
        let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        f?.mark(r.parts(tap ? CGRect(x: a.x, y: a.y, width: 0, height: 0) : box), tap: tap, s)
    }
    func marks(in r: CGRect) -> HandMarks {
        var k = HandMarks()
        if case .new(let a, let b) = held, a.far(b) >= 5 {
            k.dashes.addRect(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
            return k
        }
        guard let f, let q = f.phase == .going ? f.live : f.box else { return k }
        let b = r.points(q)
        if f.phase == .finding { k.dashes.addRect(b); return k }
        k.line.addRoundedRect(in: b, cornerWidth: min(4, b.width / 2), cornerHeight: min(4, b.height / 2))
        if f.phase == .adjust { k.dots.grips(grips(b)) } else { k.dots.dot(CGPoint(x: b.midX, y: b.midY), 3) }
        return k
    }
    func cursors(in r: CGRect) -> [(CGRect, NSCursor)] {
        guard let f, f.phase == .mark || f.phase == .adjust else { return [(r, .arrow)] }
        var out: [(CGRect, NSCursor)] = [(r, .crosshair)]
        if f.phase == .adjust, let b = f.box.map({ r.points($0) }) {
            out.append((b.insetBy(dx: 8, dy: 8), .openHand))
            for (n, g) in grips(b).enumerated() { out.append((CGRect(x: g.x - 9, y: g.y - 9, width: 18, height: 18), CGRect.cursor(CGRect.edges[n].0, CGRect.edges[n].1))) }
        }
        return out
    }
}
extension CGPoint { func far(_ b: CGPoint) -> CGFloat { hypot(x - b.x, y - b.y) } }

// MARK: - The area of an adjustment layer

@MainActor
final class AreaHand: PictureHand {
    let s: Session
    init(s: Session) { self.s = s }
    private enum Grip { case all, turn, edge(Int, Int) }
    private var held: (grip: Grip, was: ClipTransform, from: CGPoint, moved: Bool)?
    private var snap: (x: Double?, y: Double?) = (nil, nil)

    private var o: Overlay? { s.shownArea }
    private func shown(_ o: Overlay) -> ClipTransform { OverlayStore.shared.shown(o, at: s.stage.time) }
    /// From the middle of the area, in points, to the view.
    private func spot(_ t: ClipTransform, _ r: CGRect, _ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: r.midX + t.x * r.width + x * cos(t.rotation) - y * sin(t.rotation), y: r.midY + t.y * r.height + x * sin(t.rotation) + y * cos(t.rotation))
    }
    private func half(_ t: ClipTransform, _ r: CGRect) -> CGSize { CGSize(width: abs(t.scale * t.stretchX) * r.width / 2, height: abs(t.scale * t.stretchY) * r.height / 2) }
    private func grips(_ t: ClipTransform, _ r: CGRect) -> [CGPoint] { let h = half(t, r); return CGRect.edges.map { ex, ey in spot(t, r, Double(ex) * h.width, Double(ey) * h.height) } }
    private func knob(_ t: ClipTransform, _ r: CGRect) -> CGPoint { spot(t, r, 0, -half(t, r).height - 26) }
    private func covers(_ t: ClipTransform, _ r: CGRect, _ m: CGPoint) -> Bool {
        let dx = m.x - r.midX - t.x * r.width, dy = m.y - r.midY - t.y * r.height, h = half(t, r)
        return abs(dx * cos(t.rotation) + dy * sin(t.rotation)) <= h.width && abs(dy * cos(t.rotation) - dx * sin(t.rotation)) <= h.height
    }

    func down(_ m: CGPoint, in r: CGRect, _ e: Press) -> Bool {
        guard let o else { return false }
        let t = shown(o), g = grips(t, r)
        if knob(t, r).far(m) < 11 { held = (.turn, t, m, false); return true }
        if let n = g.indices.min(by: { g[$0].far(m) < g[$1].far(m) }), g[n].far(m) < 11 { held = (.edge(CGRect.edges[n].0, CGRect.edges[n].1), t, m, false); return true }
        guard covers(t, r, m) else { return false }
        held = (.all, t, m, false)
        return true
    }
    func dragged(_ m: CGPoint, in r: CGRect, _ e: Press) {
        guard var h = held, let o else { return }
        if !h.moved, h.from.far(m) < 3 { return }
        h.moved = true
        held = h
        snap = (nil, nil)
        var n = h.was
        switch h.grip {
        case .all:
            n.x += (m.x - h.from.x) / r.width
            n.y += (m.y - h.from.y) / r.height
            if e.shift { if abs(n.x - h.was.x) * r.width > abs(n.y - h.was.y) * r.height { n.y = h.was.y } else { n.x = h.was.x } }
            if !e.exact {
                if abs(n.x) * r.width < 7 { n.x = 0; snap.x = 0.5 }
                if abs(n.y) * r.height < 7 { n.y = 0; snap.y = 0.5 }
            }
        case .turn:
            let c = spot(h.was, r, 0, 0)
            var a = Double(atan2(m.y - c.y, m.x - c.x)) + Double.pi / 2
            if !e.exact || e.shift { let step = Double.pi / (e.shift ? 12 : 2), near = (a / step).rounded() * step; if e.shift || abs(a - near) < 0.04 { a = near } }
            n.rotation = remainder(a, 2 * .pi)
        case .edge(let ex, let ey):
            // the edge across from it stays where it was
            let was = half(h.was, r), cr = cos(h.was.rotation), sr = sin(h.was.rotation)
            let dx = (m.x - h.from.x) * cr + (m.y - h.from.y) * sr, dy = (m.y - h.from.y) * cr - (m.x - h.from.x) * sr
            var w = max(12, 2 * was.width + Double(ex) * dx), v = max(12, 2 * was.height + Double(ey) * dy)
            if e.shift, ex != 0, ey != 0 { let k = max(w / (2 * was.width), v / (2 * was.height)); (w, v) = (2 * was.width * k, 2 * was.height * k) }
            let k = max(0.01, abs(h.was.scale))
            if ex != 0 { n.stretchX = w / (r.width * k) }
            if ey != 0 { n.stretchY = v / (r.height * k) }
            let mx = Double(ex) * (w / 2 - was.width), my = Double(ey) * (v / 2 - was.height)
            n.x += (mx * cr - my * sr) / r.width
            n.y += (mx * sr + my * cr) / r.height
        }
        let id = o.id, now = s.stage.time
        // (what it sticks to moves it too, that isn't its own place)
        let own = OverlayStore.shared.base(n, o, at: now)
        s.preview(still: true) { q in if let k = q.overlays.firstIndex(where: { $0.id == id }) { q.overlays[k].changePose(at: now) { t, _ in t = own } } }
    }
    func up(_ m: CGPoint, in r: CGRect, _ e: Press) {
        if held?.moved == true { s.keepPreview(L("Area", "Oblast"), still: true) }
        (held, snap) = (nil, (nil, nil))
    }
    func marks(in r: CGRect) -> HandMarks {
        var k = HandMarks()
        guard let o else { return k }
        let t = shown(o), g = grips(t, r), h = half(t, r)
        (k.x, k.y) = snap
        let box = [g[0], g[2], g[4], g[6]]
        if o.area?.shape == .ellipse {
            k.line.addLines(between: (0..<72).map { i in let a = Double(i) / 36 * .pi; return spot(t, r, h.width * cos(a), h.height * sin(a)) })
            k.line.closeSubpath()
            k.dashes.addLines(between: box)
            k.dashes.closeSubpath()
        } else {
            k.line.addLines(between: box)
            k.line.closeSubpath()
        }
        let top = knob(t, r)
        k.line.move(to: g[1])
        k.line.addLine(to: top)
        k.dots.dot(top, 5)
        k.dots.grips(g, turn: t.rotation)
        return k
    }
    func cursors(in r: CGRect) -> [(CGRect, NSCursor)] {
        guard let o else { return [] }
        let t = shown(o), k = knob(t, r)
        var out: [(CGRect, NSCursor)] = []
        if abs(t.rotation) < 0.01 {
            let h = half(t, r), c = spot(t, r, 0, 0)
            out.append((CGRect(x: c.x - h.width, y: c.y - h.height, width: 2 * h.width, height: 2 * h.height).insetBy(dx: 7, dy: 7), .openHand))
        }
        for (n, g) in grips(t, r).enumerated() { out.append((CGRect(x: g.x - 9, y: g.y - 9, width: 18, height: 18), abs(t.rotation) < 0.3 ? CGRect.cursor(CGRect.edges[n].0, CGRect.edges[n].1) : .crosshair)) }
        out.append((CGRect(x: k.x - 9, y: k.y - 9, width: 18, height: 18), .openHand))
        return out
    }
}

// MARK: - A crop drawn by hand

/// Drawing around something makes the whole shape at once. Clicks make it point by point, a click on the first one closes
/// it. After that a point is dragged, a click on the line adds one, a double click takes one away, inside it all moves.
@MainActor
final class CurveHand: PictureHand {
    let s: Session, id: UUID
    init(s: Session, id: UUID) { (self.s, self.id) = (s, id) }
    private enum Held { case press(CGPoint), draw([CGPoint]), point(Int, was: CropRect, from: CGPoint, moved: Bool), all(was: CropRect, from: CGPoint, moved: Bool) }
    private var held: Held?

    private var crop: CropRect { s.p.looks([id], at: s.stage.time).first?.crop ?? { var c = CropRect(); c.kind = .curve; return c }() }
    private func places(_ c: CropRect, _ r: CGRect) -> [CGPoint] {
        guard let q = s.sight(id, whole: true) else { return [] }
        return c.points.map { r.point(q.seen(CGPoint(x: $0.x, y: $0.y))) }
    }
    private func own(_ m: CGPoint, _ r: CGRect) -> CropPoint? {
        guard let q = s.sight(id, whole: true)?.own(r.part(m)) else { return nil }
        return CropPoint(x: min(max(Double(q.x), -0.5), 1.5), y: min(max(Double(q.y), -0.5), 1.5))
    }
    private func edit(_ body: @escaping (inout CropRect) -> Void) -> (inout Project) -> Void {
        let id = id, t = s.p.hasKeys(id) ? s.stage.time : nil
        return { q in q.eachLook([id], at: t) { l in var c = l.crop ?? CropRect(); c.kind = .curve; body(&c); l.crop = c } }
    }
    private func keep(_ body: @escaping (inout CropRect) -> Void) { let e = edit(body); s.change(Tool.crop.name, still: true) { e(&$0) } }

    func down(_ m: CGPoint, in r: CGRect, _ e: Press) -> Bool {
        let c = crop, pts = places(c, r)
        if let k = pts.indices.min(by: { pts[$0].far(m) < pts[$1].far(m) }), pts[k].far(m) < 11 {
            if e.clicks == 2 {
                keep { if k < $0.points.count { $0.points.remove(at: k) }; if $0.points.count < 3 { $0.closed = false } }
                held = nil
            } else { held = .point(k, was: c, from: m, moved: false) }
            return true
        }
        if c.closed, pts.count >= 3, let (_, d) = CurveMask.nearestSide(m, pts), d > 8, CropCurve.path(pts, choppy: c.choppy).contains(m) { held = .all(was: c, from: m, moved: false); return true }
        held = .press(m)
        return true
    }
    func dragged(_ m: CGPoint, in r: CGRect, _ e: Press) {
        switch held {
        case .press(let a): if a.far(m) > 5 { held = .draw([a, m]) }
        case .draw(let line): held = .draw(line + [m])
        case .point(let k, let was, let from, let moved):
            guard moved || from.far(m) >= 2, let a = own(from, r), let b = own(m, r), k < was.points.count else { return }
            held = .point(k, was: was, from: from, moved: true)
            var n = was.points[k]
            (n.x, n.y) = (n.x + b.x - a.x, n.y + b.y - a.y)
            let e = edit { if k < $0.points.count { $0.points[k] = n } }
            s.preview(still: true) { e(&$0) }
        case .all(let was, let from, let moved):
            guard moved || from.far(m) >= 3, let a = own(from, r), let b = own(m, r) else { return }
            held = .all(was: was, from: from, moved: true)
            let new = was.points.map { p in var n = p; (n.x, n.y) = (p.x + b.x - a.x, p.y + b.y - a.y); return n }
            let e = edit { $0.points = new }
            s.preview(still: true) { e(&$0) }
        case nil: break
        }
    }
    func up(_ m: CGPoint, in r: CGRect, _ e: Press) {
        let was = held
        held = nil
        switch was {
        case .draw(let line):
            guard let o = CurveMask.outline(line), case let new = o.compactMap({ own($0, r) }), new.count >= 3 else { return }
            keep { $0.points = new; $0.closed = true }
        case .press(let a):
            guard let p = own(a, r) else { return }
            let c = crop
            switch CurveMask.tap(a, points: places(c, r), closed: c.closed, reach: 11) {
            case .append: keep { $0.points.append(p); $0.closed = false }
            case .close: keep { $0.closed = true }
            case .insert(let n): keep { $0.points.insert(p, at: min(n, $0.points.count)) }
            case .none: break
            }
        case .point(let k, let c, _, let moved):
            if moved { s.keepPreview(Tool.crop.name, still: true) } else if k == 0, !c.closed, c.points.count >= 3 { keep { $0.closed = true } }
        case .all(_, _, let moved): if moved { s.keepPreview(Tool.crop.name, still: true) }
        case nil: break
        }
    }
    func marks(in r: CGRect) -> HandMarks {
        var k = HandMarks()
        let c = crop, pts = places(c, r)
        if case .draw(let line) = held { k.line.addLines(between: line); return k }
        if pts.count >= 2 {
            let open = !c.closed
            k.line.addPath(CropCurve.path(pts, choppy: c.choppy, open: open))
            // where it will close
            if open, pts.count >= 3 { k.dashes.move(to: pts.last!); k.dashes.addLine(to: pts[0]) }
        }
        for (n, p) in pts.enumerated() { k.dots.dot(p, n == 0 && !c.closed && pts.count >= 3 ? 7 : 4.5) }
        return k
    }
    func cursors(in r: CGRect) -> [(CGRect, NSCursor)] {
        let c = crop, pts = places(c, r)
        var out: [(CGRect, NSCursor)] = [(r.insetBy(dx: -40, dy: -40), .crosshair)]
        for p in pts { out.append((CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16), .openHand)) }
        return out
    }
}
