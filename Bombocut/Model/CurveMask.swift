import CoreGraphics

/// Crop > Curve on the preview (iOS 1.5.2 30, several shapes and the picked point iOS 1.6 13): what a finger does, and
/// how one stroke becomes an outline. Works in screen points (what the finger sees), so the reach and the detail feel
/// the same at any zoom.
enum CurveMask {
    /// A shape of the mask as it is on the screen.
    struct Shape: Equatable {
        var points: [CGPoint]
        var closed: Bool
        var drawn: Bool { points.count >= 3 }
        var open: Bool { !closed || !drawn }
    }

    /// One point of the mask.
    struct Spot: Hashable {
        var shape: Int
        var index: Int
    }

    /// What a tap on the curve editor does.
    enum Tap: Equatable {
        case start                                      // away from everything: the first point of one more shape
        case append(shape: Int)                         // an open shape: its next point, after the last one
        case close(shape: Int)                          // on the first point of an open shape (three points or more)
        case insert(shape: Int, at: Int, along: Double) // on a finished line: a point there, `along` that side
        case pick(Spot)                                 // on a point: it is the picked one
        case remove(Spot)                               // on the picked point again
        case unpick                                     // elsewhere while one is picked
        case none
    }

    /// What one finger moves.
    enum Grab: Equatable {
        case point(Spot)
        case shape(Int)
        case stroke
        case none
    }

    /// How far from a line (or from the point that closes a shape) a finger still counts as on it.
    static let reach: CGFloat = 24
    /// How far from a point.
    static let pointReach: CGFloat = 20
    /// The picked point holds on a little: between two close ones the second tap still means the same one.
    static let pickedPull: CGFloat = 6

    /// The shape still being tapped together.
    static func openShape(_ shapes: [Shape]) -> Int? { shapes.lastIndex(where: \.open) }

    /// The point under a finger: the nearest one, the picked one a little sooner.
    static func spot(_ p: CGPoint, _ shapes: [Shape], picked: Spot?, only: Int? = nil) -> Spot? {
        var best: (Spot, CGFloat)?
        for (s, shape) in shapes.enumerated() where only == nil || only == s {
            for (i, q) in shape.points.enumerated() {
                let d = hypot(p.x - q.x, p.y - q.y)
                guard d <= pointReach else { continue }
                let at = Spot(shape: s, index: i), felt = at == picked ? d - pickedPull : d
                if best == nil || felt < best!.1 { best = (at, felt) }
            }
        }
        return best?.0
    }

    /// A tap at `p`. `held`: the finger stayed down for a while, that never deletes anything.
    static func tap(_ p: CGPoint, _ shapes: [Shape], choppy: Bool, picked: Spot?, held: Bool = false) -> Tap {
        let open = openShape(shapes)
        // closing comes first, also when that first point is the picked one
        if let o = open, shapes[o].points.count >= 3, let f = shapes[o].points.first, hypot(p.x - f.x, p.y - f.y) <= reach {
            let near = spot(p, shapes, picked: nil, only: o)
            if near == nil || near == Spot(shape: o, index: 0) { return .close(shape: o) }
        }
        // a shape being tapped together goes on over the points of the others (from its second point on: until then a
        // tap on a point rather means that point)
        let busy = open.flatMap { shapes[$0].points.count >= 2 ? $0 : nil }
        if let at = spot(p, shapes, picked: picked, only: busy) {
            if at != picked { return .pick(at) }
            return held ? .none : .remove(at)
        }
        if let o = open { return .append(shape: o) }
        var line: (shape: Int, side: Side)?
        for (s, shape) in shapes.enumerated() {
            guard let d = nearestSide(p, shape.points, choppy: choppy), d.distance <= reach else { continue }
            if line == nil || d.distance < line!.side.distance { line = (s, d) }
        }
        if let l = line { return .insert(shape: l.shape, at: l.side.index, along: l.side.along) }
        if picked != nil { return .unpick }
        // inside a finished shape there is nothing to add
        return inside(p, shapes, choppy: choppy) == nil ? .start : .none
    }

    /// What a finger that went down at `p` and moves takes along. Points: a point, or the shape around it. Draw: the
    /// finger draws, only the picked point can be dragged there too.
    static func grab(_ p: CGPoint, _ shapes: [Shape], choppy: Bool, picked: Spot?, draws: Bool) -> Grab {
        let at = spot(p, shapes, picked: picked)
        if draws {
            if let at, at == picked { return .point(at) }
            return .stroke
        }
        if let at { return .point(at) }
        return inside(p, shapes, choppy: choppy).map { .shape($0) } ?? .none
    }

    /// The shape `p` is in. In more than one: the smallest, so one lying in a bigger one can be reached.
    static func inside(_ p: CGPoint, _ shapes: [Shape], choppy: Bool) -> Int? {
        shapes.indices
            .filter { shapes[$0].drawn && CropCurve.path(shapes[$0].points, choppy: choppy).contains(p) }
            .min { abs(area(shapes[$0].points)) < abs(area(shapes[$1].points)) }
    }

    /// A side of a finished shape: the index a point put there gets, how far along the side and how far away it is.
    struct Side: Equatable {
        var index: Int
        var along: Double
        var distance: CGFloat
    }

    /// The side nearest to `p`, measured to the line as it is drawn (a Smooth one runs beside the straight joins).
    static func nearestSide(_ p: CGPoint, _ pts: [CGPoint], choppy: Bool) -> Side? {
        guard pts.count >= 2 else { return nil }
        let steps = choppy || pts.count < 3 ? 1 : 12
        var best: Side?
        for i in pts.indices {
            var a = pts[i]
            for k in 0..<steps {
                let to = Double(k + 1) / Double(steps)
                let b = CropCurve.point(pts, side: i, along: to, choppy: choppy)
                let t = nearest(p, a, b)
                let d = hypot(a.x + t * (b.x - a.x) - p.x, a.y + t * (b.y - a.y) - p.y)
                if best == nil || d < best!.distance { best = Side(index: i + 1, along: (Double(k) + Double(t)) / Double(steps), distance: d) }
                a = b
            }
        }
        return best
    }

    /// How far along the segment (0...1) its nearest place to `p` is.
    private static func nearest(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let t: CGFloat = len2 > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2 : 0
        return min(max(t, 0), 1)
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let t = nearest(p, a, b)
        return hypot(a.x + t * (b.x - a.x) - p.x, a.y + t * (b.y - a.y) - p.y)
    }

    // MARK: Drawing with one finger

    /// The fewest and the most points a drawn outline gets: a short, simple stroke gets the fewest, a long or
    /// jagged one more, never past the most (enough to follow a person, few enough to drag one by one).
    static let fewest = 12
    static let most = 40

    /// One finger stroke around something (screen points, in the order drawn) to a closed outline of a sensible
    /// number of points: the wobble is smoothed out, then Ramer-Douglas-Peucker keeps the points that carry the
    /// shape. Nil for a stroke too short to be an outline.
    static func outline(_ stroke: [CGPoint]) -> [CGPoint]? {
        // drop the points the finger barely moved between
        var pts: [CGPoint] = []
        for p in stroke where pts.last.map({ hypot(p.x - $0.x, p.y - $0.y) >= 2 }) ?? true { pts.append(p) }
        // the end where it met the start again (the stroke closes itself)
        while pts.count > 3, let f = pts.first, let l = pts.last, hypot(l.x - f.x, l.y - f.y) < 4 { pts.removeLast() }
        let length = perimeter(pts)
        guard pts.count >= 3, length >= 40 else { return nil }
        // something to keep inside: a straight swipe or a scribble back and forth has (almost) no area
        guard abs(area(pts)) >= max(150, 0.002 * length * length) else { return nil }
        pts = evenly(pts, step: max(2, length / 400))
        pts = smoothed(pts, passes: 2)

        // how close the outline stays to the stroke: a few points on screen, a little more for a longer outline;
        // so a longer or more jagged stroke keeps more points, kept within fewest...most
        var eps = max(1.5, min(6, length * 0.004))
        var out = simplify(pts, eps: eps)
        var tries = 0
        while tries < 40 && out.count > most {
            eps *= 1.2; out = simplify(pts, eps: eps); tries += 1
        }
        while tries < 80 && out.count < fewest && eps > 0.05 {
            eps *= 0.8; out = simplify(pts, eps: eps); tries += 1
        }
        if out.count > most { out = everyNth(out, most) }
        if out.count < fewest { out = evenly(pts, count: fewest) }
        return out.count >= 3 ? out : nil
    }

    /// Ramer-Douglas-Peucker on a closed outline: split at the point farthest from the first, simplify both halves.
    static func simplify(_ pts: [CGPoint], eps: CGFloat) -> [CGPoint] {
        guard pts.count > 3 else { return pts }
        var far = 0, fd: CGFloat = -1
        for (i, p) in pts.enumerated() {
            let d = hypot(p.x - pts[0].x, p.y - pts[0].y)
            if d > fd { fd = d; far = i }
        }
        guard far > 0 else { return pts }
        let a = rdp(Array(pts[0...far]), eps)
        let b = rdp(Array(pts[far...]) + [pts[0]], eps)
        return Array(a.dropLast()) + Array(b.dropLast())
    }

    /// Ramer-Douglas-Peucker on an open line: its ends always stay.
    static func rdp(_ pts: [CGPoint], _ eps: CGFloat) -> [CGPoint] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (s, e) = stack.popLast() {
            guard e > s + 1 else { continue }
            var best = s, bd: CGFloat = -1
            for i in (s + 1)..<e {
                let d = segmentDistance(pts[i], pts[s], pts[e])
                if d > bd { bd = d; best = i }
            }
            if bd > eps {
                keep[best] = true
                stack.append((s, best))
                stack.append((best, e))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    /// Each point moved toward the middle of its neighbours (around the closed outline): the finger's wobble goes,
    /// the shape stays.
    static func smoothed(_ pts: [CGPoint], passes: Int) -> [CGPoint] {
        let n = pts.count
        guard n >= 5 else { return pts }
        var cur = pts
        for _ in 0..<passes {
            var next = cur
            for i in 0..<n {
                let a = cur[(i - 2 + n) % n], b = cur[(i - 1 + n) % n], c = cur[i], d = cur[(i + 1) % n], e = cur[(i + 2) % n]
                next[i] = CGPoint(x: (a.x + 2 * b.x + 3 * c.x + 2 * d.x + e.x) / 9,
                                  y: (a.y + 2 * b.y + 3 * c.y + 2 * d.y + e.y) / 9)
            }
            cur = next
        }
        return cur
    }

    /// Length around the closed outline.
    static func perimeter(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count >= 2 else { return 0 }
        var l: CGFloat = 0
        for i in 0..<pts.count {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            l += hypot(b.x - a.x, b.y - a.y)
        }
        return l
    }

    /// The area inside the closed outline (shoelace; its sign says which way it was drawn).
    static func area(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count >= 3 else { return 0 }
        var a: CGFloat = 0
        for i in 0..<pts.count {
            let p = pts[i], q = pts[(i + 1) % pts.count]
            a += p.x * q.y - q.x * p.y
        }
        return a / 2
    }

    /// The closed outline walked at equal steps (so a slow and a fast part of the stroke weigh the same).
    static func evenly(_ pts: [CGPoint], step: CGFloat) -> [CGPoint] {
        let n = max(Int((perimeter(pts) / max(step, 0.1)).rounded()), 3)
        return evenly(pts, count: n)
    }

    /// `count` points at equal distances around the closed outline.
    static func evenly(_ pts: [CGPoint], count: Int) -> [CGPoint] {
        let total = perimeter(pts)
        guard pts.count >= 2, total > 0, count >= 1 else { return pts }
        let step = total / CGFloat(count)
        var out: [CGPoint] = []
        var i = 0
        var into: CGFloat = 0     // how far along side i the next point is
        var a = pts[0], b = pts[1 % pts.count]
        var side = hypot(b.x - a.x, b.y - a.y)
        while out.count < count {
            while into > side && i < pts.count {
                into -= side
                i += 1
                a = pts[i % pts.count]; b = pts[(i + 1) % pts.count]
                side = hypot(b.x - a.x, b.y - a.y)
            }
            let t = side > 0 ? min(into / side, 1) : 0
            out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            into += step
        }
        return out
    }

    private static func everyNth(_ pts: [CGPoint], _ count: Int) -> [CGPoint] {
        guard pts.count > count, count > 0 else { return pts }
        return (0..<count).map { pts[$0 * pts.count / count] }
    }
}

/// One finger on the curve editor (iOS 1.6 13): a tap, or a drag. A tap may slip a few points. Once the finger has been
/// down for a moment it is placing something, and the smallest move is a drag: nudging the picked point never counts as
/// the tap that deletes it. A second finger (zooming the view) takes it all back.
struct CurveFinger {
    enum Step: Equatable {
        case none
        /// It started to drag: where it went down and where it is.
        case began(CGPoint, CGPoint)
        case moved(CGPoint)
        case ended
        case tapped(CGPoint, held: Bool)
        /// A second finger came down. `undo`: right after the first one, so what it moved wasn't meant.
        case spoiled(undo: Bool)
    }

    /// A tap is shorter than this.
    static let short = 0.3
    /// How far a tap may slip, and how far a finger that stays down may shake.
    static let slip: CGFloat = 6
    static let shake: CGFloat = 2.5

    private var start: CGPoint = .zero
    private var since = 0.0
    private(set) var dragging = false
    private(set) var down = false

    mutating func down(_ p: CGPoint, _ t: Double) {
        (start, since, dragging, down) = (p, t, false, true)
    }

    mutating func move(_ p: CGPoint, _ t: Double) -> Step {
        guard down else { return .none }
        if dragging { return .moved(p) }
        guard hypot(p.x - start.x, p.y - start.y) > (t - since < Self.short ? Self.slip : Self.shake) else { return .none }
        dragging = true
        return .began(start, p)
    }

    mutating func up(_ t: Double) -> Step {
        guard down else { return .none }
        down = false
        if dragging { dragging = false; return .ended }
        return .tapped(start, held: t - since >= Self.short)
    }

    /// A second finger, or the system took the touch away.
    mutating func spoil(_ t: Double) -> Step {
        guard down else { return .none }
        (down, dragging) = (false, false)
        return .spoiled(undo: t - since < 2 * Self.short)
    }
}
