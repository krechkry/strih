import CoreGraphics
import Foundation

/// Where a clip's own picture lies in the video: from its footage (0 to 1 from the top left) to the picture of the video
/// (the same) and back. With everything that moves it: keyframes, AutoZoom, stabilization, tracking, what it sticks to.
/// For marking something in the picture with the mouse, or by a model that has seen a frame. (A turn in 3D is left out.)
struct Sight {
    let map: CGAffineTransform

    /// `at`: seconds of the video. `whole`: as it is drawn while its crop is being set, without AutoZoom.
    init?(_ c: Clip, start: Double, state: LookState, at t: Double, canvas p: Canvas, pin: PinPath? = nil, whole: Bool = false) {
        guard !c.isGap else { return nil }
        let long = max(0.01, c.duration), local = min(max(0, t - start), long), s = c.retime.source(atLocal: local), A = p.aspect
        var tr = state.look(atSource: s).transform
        if !whole, let z = state.autoZoom { tr = z.apply(tr, at: local / long) }
        if let pin { tr = pin.apply(tr, at: t, aspect: A) }
        let size = CGSize(width: 1000 * A, height: 1000), shape = max(0.01, c.aspect ?? A), src = CGSize(width: 1000 * shape, height: 1000)
        let q = FrameCompositor.placement(source: src, fill: state.fill, transform: tr, stab: state.stab.map { $0.pose(at: s) }, follow: state.track.map { $0.follow(at: s) },
                                          flip: state.crop(atSource: s).flipScale, in: size)
        let up = CGAffineTransform(a: src.width, b: 0, c: 0, d: -src.height, tx: 0, ty: src.height)
        let down = CGAffineTransform(a: 1 / size.width, b: 0, c: 0, d: -1 / size.height, tx: 0, ty: 1)
        map = up.concatenating(q.stab).concatenating(q.place).concatenating(down)
        guard abs(map.a * map.d - map.b * map.c) > 1e-9 else { return nil }
    }

    /// A frame drawn into a frame of the same size.
    fileprivate init?(stab: CGAffineTransform, place: CGAffineTransform, _ size: CGSize) {
        map = CGAffineTransform(a: size.width, b: 0, c: 0, d: -size.height, tx: 0, ty: size.height).concatenating(stab).concatenating(place).concatenating(CGAffineTransform(a: 1 / size.width, b: 0, c: 0, d: -1 / size.height, tx: 0, ty: 1))
        guard abs(map.a * map.d - map.b * map.c) > 1e-9 else { return nil }
    }
    /// A picture, a text or a drawn thing. `base`: its size before it is scaled, in parts of the picture of the video,
    /// `t`: where it is seen.
    init?(base: CGSize, _ t: ClipTransform, flip: (x: CGFloat, y: CGFloat), canvas p: Canvas) {
        let size = CGSize(width: 1000 * p.aspect, height: 1000), w = base.width * size.width, h = base.height * size.height
        map = CGAffineTransform(translationX: -0.5, y: -0.5).concatenating(CGAffineTransform(scaleX: w * flip.x, y: h * flip.y)).concatenating(t.onCanvas(w, h, canvas: size))
            .concatenating(CGAffineTransform(scaleX: 1 / size.width, y: 1 / size.height))
        guard abs(map.a * map.d - map.b * map.c) > 1e-9 else { return nil }
    }

    func seen(_ x: CGPoint) -> CGPoint { x.applying(map) }
    func own(_ x: CGPoint) -> CGPoint { x.applying(map.inverted()) }
    /// A box around the same box on the other side.
    func seen(_ r: CGRect) -> CGRect { Self.around(r, map) }
    /// Inside of the footage. nil: it lies beside it.
    func own(_ r: CGRect) -> CGRect? {
        let b = Self.around(r, map.inverted()).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return b.isNull || b.width < 0.005 || b.height < 0.005 ? nil : b
    }
    private static func around(_ r: CGRect, _ m: CGAffineTransform) -> CGRect {
        let p = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)].map { $0.applying(m) }
        let x = p.map(\.x), y = p.map(\.y)
        return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
    }
    /// Its middle, size (parts of the picture's width and height) and turn, for the frame around it.
    func box(aspect A: Double) -> (x: Double, y: Double, w: Double, h: Double, turn: Double) {
        let o = seen(CGPoint(x: 0.5, y: 0.5)), a = seen(CGPoint(x: 1, y: 0.5)), b = seen(CGPoint(x: 0.5, y: 1))
        let ax = Double(a.x - o.x) * A, ay = Double(a.y - o.y), bx = Double(b.x - o.x) * A, by = Double(b.y - o.y)
        // (mirrored it goes the other way, the frame doesn't)
        let turn = ax < 0 ? atan2(-ay, -ax) : atan2(ay, ax)
        return (Double(o.x) - 0.5, Double(o.y) - 0.5, 2 * hypot(ax, ay) / A, 2 * hypot(bx, by), turn)
    }
}

extension Project {
    /// `state`: how a clip looks (the window has it ready, otherwise it is made from the clip).
    func sight(_ id: UUID, at t: Double, whole: Bool = false, pin: PinPath? = nil, state: (Clip) -> LookState = { $0.lookState }) -> Sight? {
        // (a Stack: its picture is the whole frame, with its own layer over it)
        if let x = stacks.first(where: { $0.id == id }), let r = stackTime(x) {
            let long = max(0.01, r.end - r.start), l = min(max(0, t - r.start), long), size = CGSize(width: 1000 * canvas.aspect, height: 1000), layer = x.clipIDs.first.flatMap { StackStore.shared.layer($0) }
            var tr = x.look(at: l).transform
            if !whole, let z = x.autoZoom { tr = z.apply(tr, at: l / long) }
            let q = FrameCompositor.placement(source: size, fill: false, transform: tr, stab: layer?.stab.map { $0.pose(at: l, between: true) }, follow: layer?.track.map { $0.follow(at: l) }, flip: x.crop.flipScale, in: size)
            return Sight(stab: q.stab, place: q.place, size)
        }
        if let o = overlays.first(where: { $0.id == id }), !o.isAdjustment, o.asClip(canvas: canvas.aspect) == nil {
            let A = canvas.aspect, size = CGSize(width: 1000 * A, height: 1000), b = OverlayRenderer.shared.baseSize(o, canvas: size, canvasAspect: A), own = o.pose(at: t).transform
            return Sight(base: CGSize(width: b.width / size.width, height: b.height / size.height), pin?.apply(own, at: t, aspect: A) ?? own, flip: o.crop(at: t).flipScale, canvas: canvas)
        }
        guard let c = clips.first(where: { $0.id == id }) ?? overlays.first(where: { $0.id == id })?.asClip(canvas: canvas.aspect),
              let start = placedClips.first(where: { $0.clip.id == id })?.start ?? overlays.first(where: { $0.id == id })?.start else { return nil }
        return Sight(c, start: start, state: state(c), at: t, canvas: canvas, pin: pin, whole: whole)
    }
    /// The video something can stick to at a place of the picture: the highest footage there under the thing itself. The
    /// thing and everything over it doesn't count.
    func footage(at t: Double, _ x: CGPoint, under id: UUID?, state: (Clip) -> LookState = { $0.lookState }) -> Clip? {
        let lanes = overlayLanes, top = id.flatMap { lanes[$0] } ?? .max
        func sees(_ c: Clip, _ start: Double) -> Bool {
            guard !c.still, !c.isGap, !c.isOff, c.gifLoop == nil, t >= start - 0.001, t < start + c.duration, let s = Sight(c, start: start, state: state(c), at: t, canvas: canvas) else { return false }
            let q = s.own(x)
            return q.x >= 0 && q.x <= 1 && q.y >= 0 && q.y <= 1
        }
        let over = overlays.filter { $0.id != id && $0.clip != nil && $0.pin == nil && (lanes[$0.id] ?? 0) < top }.sorted { (lanes[$0.id] ?? 0) > (lanes[$1.id] ?? 0) }
        for o in over { if let c = o.asClip(canvas: canvas.aspect), sees(c, o.start) { return c } }
        return placedClips.last { sees($0.clip, $0.start) }?.clip
    }
}
