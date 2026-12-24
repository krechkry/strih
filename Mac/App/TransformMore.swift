import SwiftUI
@testable import Bombocut

// The rest of the iPhone's Transform: a turn in 3D, stretching, the point it turns around, footage from an anamorphic
// lens. Closed until somebody needs it. And AutoZoom from one frame to another, set in the picture.

struct TransformMore: View {
    let s: Session, all: [Looks]
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    @AppStorage("macStretchLinked") private var linked = false
    private var t: ClipTransform { all[0].transform }
    private func dial(_ name: String, _ v: Double, _ r: ClosedRange<Double>, _ zero: Double, times: Double = 100, _ unit: String = "%", _ get: @escaping (ClipTransform) -> Double, _ put: @escaping (inout ClipTransform, Double) -> Void) -> some View {
        Dial(title: name, value: v, range: r, zero: zero, times: times, unit: unit, mixed: all.contains { abs(get($0.transform) - v) > 0.004 }, live: { n in live { put(&$0.transform, n) } }, done: { s.keepPreview(name, still: true) })
    }

    var body: some View {
        turn
        shape
    }
    private var turn: some View {
        let deg = 180 / Double.pi, full = -2 * Double.pi...2 * Double.pi, name = L("Turn in 3D", "Natočení ve 3D")
        return Fold(title: name, changed: all.contains { $0.transform.has3D }, open: false, reset: { set(name) { l in (l.transform.tiltX, l.transform.tiltY, l.transform.roll, l.transform.perspective, l.transform.depth, l.transform.hideBack) = (0, 0, 0, 0.5, 0, false) } }) {
            dial(loc("Tilt X"), t.tiltX, full, 0, times: deg, "°", \.tiltX) { $0.tiltX = $1 }
            dial(loc("Tilt Y"), t.tiltY, full, 0, times: deg, "°", \.tiltY) { $0.tiltY = $1 }
            dial(loc("Rotate Z"), t.roll, full, 0, times: deg, "°", \.roll) { $0.roll = $1 }
            dial(loc("Perspective"), t.perspective, 0...1, 0.5, "%", \.perspective) { $0.perspective = $1 }
            dial(loc("Depth"), t.depth, -2...0.5, 0, "%", \.depth) { $0.depth = $1 }
            SwitchRow(title: loc("Back side"), on: !t.hideBack, note: loc("Past a quarter turn the back shows, mirrored like a card.")) { v in set(name) { $0.transform.hideBack = !v } }
        }
    }
    private var shape: some View {
        let name = L("Stretch and pivot", "Roztažení a bod otáčení"), clips = s.pickedClips, squeezed = clips.contains { $0.desqueeze != nil }
        return Fold(title: name, changed: squeezed || all.contains { $0.transform.stretched || $0.transform.anchored }, open: false, reset: {
            let p = s.p
            set(name) { l in (l.transform.stretchX, l.transform.stretchY) = (1, 1); l.transform = p.pivoted(l, 0, 0) }
            if squeezed { squeeze(1) }
        }) {
            dial(loc("Stretch X"), t.stretchX, 0.2...5, 1, "%", \.stretchX) { [linked] t, v in let k = v / max(t.stretchX, 0.0001); t.stretchX = v; if linked { t.stretchY = min(20, max(0.05, t.stretchY * k)) } }
            dial(loc("Stretch Y"), t.stretchY, 0.2...5, 1, "%", \.stretchY) { [linked] t, v in let k = v / max(t.stretchY, 0.0001); t.stretchY = v; if linked { t.stretchX = min(20, max(0.05, t.stretchX * k)) } }
            SwitchRow(title: loc("Link X and Y"), on: linked) { linked = $0 }
            pivot(L("Pivot X", "Bod otáčení X"), t.anchorX) { ($0, $1.anchorY) }
            pivot(L("Pivot Y", "Bod otáčení Y"), t.anchorY) { ($1.anchorX, $0) }
            Text(L("Size, rotation and the turn in 3D go around it. The picture itself stays where it is.", "Kolem něj jde velikost, natočení i 3D. Obraz sám zůstane, kde je.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
            if !clips.isEmpty {
                PickRow(title: L("Anamorphic", "Anamorfní"), value: clips[0].desqueeze ?? 1, all: [1, 1.33, 1.5, 1.55, 1.8, 2].map { ($0, $0 == 1 ? loc("Off") : String(format: "%g×", $0)) }) { squeeze($0) }
            }
        }
    }
    private func pivot(_ name: String, _ v: Double, _ at: @escaping (Double, ClipTransform) -> (Double, Double)) -> some View {
        Dial(title: name, value: v, range: -0.5...0.5, zero: 0, unit: "%", live: { n in let p = s.p; live { l in let a = at(n, l.transform); l.transform = p.pivoted(l, a.0, a.1) } }, done: { s.keepPreview(name, still: true) })
    }
    private func squeeze(_ f: Double) {
        let ids = Set(s.pickedClips.map(\.id)), new: Double? = abs(f - 1) < 0.001 ? nil : f
        s.change(loc("Anamorphic de-squeeze"), still: true) { q in
            let A = q.canvas.aspect
            q.editClips(ids) { c in let own = (c.aspect ?? A) / (c.desqueeze ?? 1); (c.desqueeze, c.aspect) = (new, own * (new ?? 1)) }
        }
    }
}
extension Project {
    /// Its placement with the pivot elsewhere and the picture where it was.
    func pivoted(_ l: Looks, _ x: Double, _ y: Double) -> ClipTransform {
        let A = canvas.aspect, size = CGSize(width: 1000 * A, height: 1000)
        let b: CGSize = clipAnywhere(l.id).map { c in let f = c.baseFraction(canvasAspect: A); return CGSize(width: f.width * size.width, height: f.height * size.height) }
            ?? overlays.first { $0.id == l.id }.map { OverlayRenderer.shared.baseSize($0, canvas: size, canvasAspect: A) } ?? size
        // (o' = o + (L - I)(a' - a): the offset makes up for the pivot that moved)
        var t = l.transform
        let was = t.anchorPoint(b.width, b.height), turned = CGAffineTransform(scaleX: t.scale * t.stretchX, y: t.scale * t.stretchY).concatenating(CGAffineTransform(rotationAngle: t.rotation))
        (t.anchorX, t.anchorY) = (x, y)
        let now = t.anchorPoint(b.width, b.height), d = CGPoint(x: now.x - was.x, y: now.y - was.y), ld = d.applying(turned)
        t.x += Double((ld.x - d.x) / size.width)
        t.y += Double((ld.y - d.y) / size.height)
        return t
    }
}

// MARK: - AutoZoom

struct ZoomRows: View {
    let s: Session, z: AutoZoom, id: UUID?
    let live: (@escaping (inout Looks) -> Void) -> Void, set: (String, @escaping (inout Looks) -> Void) -> Void
    @State private var last = true
    /// Which of the two is being set.
    private var end: Bool { if case .zoom(_, let e) = s.inPicture { e } else { last } }
    var body: some View {
        let name = Tool.zoom.name, closer = z.end.zoom >= z.start.zoom, f = end ? z.end : z.start, e = end
        Choice(pick: Binding { closer } set: { v in set(name) { $0.autoZoom = $0.autoZoom.map { $0.turned(closer: v) } } }, all: [(true, L("Closer", "Přiblížit")), (false, L("Away", "Oddálit"))], wide: true)
        Choice(pick: Binding { e } set: { v in last = v; if let id { s.frame(id, end: v) } }, all: [(false, L("At the start", "Na začátku")), (true, L("At the end", "Na konci"))], wide: true)
        Dial(title: L("How close", "Jak blízko"), value: f.zoom, range: 1...4, zero: e ? 1.12 : 1, unit: "%", live: { v in live { if e { $0.autoZoom?.end.zoom = v } else { $0.autoZoom?.start.zoom = v } } }, done: { s.keepPreview(name, still: true) })
        if let id { Button { s.frame(id, end: e) } label: { Label(L("Set it in the picture", "Nastavit v obraze"), systemImage: "viewfinder") }.buttonStyle(Plain()).disabled(s.inPicture != nil) }
        PickRow(title: L("Movement", "Pohyb"), value: z.ease, all: [(.linear, L("Even", "Rovnoměrný")), (.smooth, L("Smooth", "Plynulý")), (.quad, L("Stronger", "Výraznější")), (.bezier, L("Strongest", "Nejvýraznější"))]) { v in set(name) { $0.autoZoom?.ease = v } }
        if z.ease != .linear {
            PickRow(title: L("Slows down", "Zpomalí"), value: z.easeDir ?? .both, all: [(.both, L("At both ends", "Na začátku i na konci")), (.in, L("At the start", "Na začátku")), (.out, L("At the end", "Na konci"))]) { v in set(name) { $0.autoZoom?.easeDir = v == .both ? nil : v } }
        }
    }
}
extension AutoZoom {
    /// The other way round: the two frames change places.
    func turned(closer: Bool) -> AutoZoom {
        guard (end.zoom >= start.zoom) != closer || abs(end.zoom - start.zoom) < 0.01 else { return self }
        var n = self
        swap(&n.start, &n.end)
        if abs(n.end.zoom - n.start.zoom) < 0.01 { if closer { n.end.zoom = min(4, n.start.zoom * 1.2) } else { n.start.zoom = min(4, n.end.zoom * 1.2) } }
        return n
    }
}
extension Session {
    /// The first or the last frame shows unzoomed, with the part of it that will be seen in a frame.
    func frame(_ id: UUID, end: Bool) {
        start(.zoom(id, end: end))
        guard let a = p.clipStart(id), let long = p.clipAnywhere(id)?.duration ?? p.overlays.first(where: { $0.id == id })?.duration else { return }
        stage.seek(end ? stage.grid(a + long - stage.frame) : stage.grid(a))
    }
}

/// The frames of an AutoZoom: the one being set can be moved and made smaller (closer), a click takes the other one.
@MainActor
final class ZoomHand: PictureHand {
    let s: Session, id: UUID, end: Bool
    init(s: Session, id: UUID, end: Bool) { (self.s, self.id, self.end) = (s, id, end) }
    private var held: (corner: Bool, was: AutoZoom.Framing, from: CGPoint, moved: Bool)?
    private var snap: (x: Double?, y: Double?) = (nil, nil)

    private var look: Looks? { s.p.looks([id]).first }
    private func box(_ f: AutoZoom.Framing, _ r: CGRect) -> CGRect {
        let t = look?.transform ?? ClipTransform(), z = max(0.05, f.zoom), k = 1 - 1 / z
        let x = 0.5 + t.x * k + f.x, y = 0.5 + t.y * k + f.y
        return CGRect(x: r.minX + (x - 0.5 / z) * r.width, y: r.minY + (y - 0.5 / z) * r.height, width: r.width / z, height: r.height / z)
    }
    private func corners(_ b: CGRect) -> [CGPoint] { [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)] }

    func down(_ m: CGPoint, in r: CGRect, _ e: Press) -> Bool {
        guard let z = look?.autoZoom else { return true }
        let f = end ? z.end : z.start, b = box(f, r), other = box(end ? z.start : z.end, r)
        if corners(b).contains(where: { $0.far(m) < 13 }) { held = (true, f, m, false) } else if b.contains(m), !(other.contains(m) && other.width < b.width * 0.98) { held = (false, f, m, false) }
        else if other.contains(m) { s.frame(id, end: !end) }
        return true
    }
    func dragged(_ m: CGPoint, in r: CGRect, _ e: Press) {
        guard var h = held, h.moved || h.from.far(m) > 2, let t = look?.transform else { return }
        h.moved = true
        held = h
        snap = (nil, nil)
        var f = h.was
        if h.corner {
            let b = box(h.was, r), c = CGPoint(x: b.midX, y: b.midY)
            f.zoom = min(4, max(1, h.was.zoom * Double(h.from.far(c) / max(8, m.far(c)))))
        } else {
            f.x += (m.x - h.from.x) / r.width
            f.y += (m.y - h.from.y) / r.height
        }
        // it stays in the picture, its edges and its middle hold on to the edges and the middle
        let k = 1 - 1 / f.zoom, half = 0.5 / f.zoom
        func fit(_ v: Double, _ own: Double, _ near: Double) -> (Double, Double?) {
            let mid = own * k + v, low = half - 0.5, high = 0.5 - half
            var c = min(max(mid, min(low, high)), max(low, high)), line: Double?
            if !e.exact { for (at, l) in [(0.0, 0.5), (low, 0), (high, 1)] where abs(c - at) < near { (c, line) = (at, l); break } }
            return (c - own * k, line)
        }
        let a = fit(f.x, t.x, 6 / r.width), b = fit(f.y, t.y, 6 / r.height)
        (f.x, f.y, snap) = (a.0, b.0, (a.1, b.1))
        s.preview(still: true) { [id, end] q in q.eachLook([id]) { if end { $0.autoZoom?.end = f } else { $0.autoZoom?.start = f } } }
    }
    func up(_ m: CGPoint, in r: CGRect, _ e: Press) {
        if held?.moved == true { s.keepPreview(Tool.zoom.name, still: true) }
        (held, snap) = (nil, (nil, nil))
    }
    func marks(in r: CGRect) -> HandMarks {
        var k = HandMarks()
        guard let z = look?.autoZoom else { return k }
        let b = box(end ? z.end : z.start, r).insetBy(dx: 1, dy: 1)
        k.line.addRect(b)
        for c in corners(b) { k.dots.dot(c, 6) }
        k.dashes.addRect(box(end ? z.start : z.end, r).insetBy(dx: 1, dy: 1))
        (k.x, k.y) = snap
        return k
    }
    func cursors(in r: CGRect) -> [(CGRect, NSCursor)] {
        guard let z = look?.autoZoom else { return [] }
        let b = box(end ? z.end : z.start, r), at: [(Int, Int)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        return [(b, .openHand)] + corners(b).enumerated().map { n, c in (CGRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22), CGRect.cursor(at[n].0, at[n].1)) }
    }
}
