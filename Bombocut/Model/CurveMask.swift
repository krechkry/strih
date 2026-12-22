import CoreGraphics

/// Crop > Curve on the preview (iOS 1.5.2 30): what a tap does, and how one finger stroke becomes an outline.
/// Works in screen points (what the finger sees), so the reach and the detail feel the same at any zoom.
enum CurveMask {
    /// What a tap on the curve editor does.
    enum Tap: Equatable {
        case append          // an open outline: the next point, after the last one
        case close           // on the first point of an open outline (three points or more): it is finished
        case insert(Int)     // a finished outline: a new point on its line, at this index
        case none
    }

    /// How far from a point or the line a finger still counts as on it.
    static let reach: CGFloat = 24

    /// A tap at `p`. Open: on the first point it closes the outline, anywhere else the point goes after the last
    /// one, so the line carries on from where it was. Closed: on the line a point goes in there, elsewhere nothing.
    static func tap(_ p: CGPoint, points: [CGPoint], closed: Bool, reach: CGFloat = CurveMask.reach) -> Tap {
        if !closed || points.count < 3 {
            if points.count >= 3, let f = points.first, hypot(p.x - f.x, p.y - f.y) <= reach { return .close }
            return .append
        }
        guard let (i, d) = nearestSide(p, points), d <= reach else { return .none }
        return .insert(i)
    }

    /// The side of a closed outline nearest to `p`: the index a point put there gets, and how far it is.
    static func nearestSide(_ p: CGPoint, _ pts: [CGPoint]) -> (index: Int, distance: CGFloat)? {
        guard pts.count >= 2 else { return nil }
        var best: (Int, CGFloat)?
        for i in 0..<pts.count {
            let d = segmentDistance(p, pts[i], pts[(i + 1) % pts.count])
            if best == nil || d < best!.1 { best = (i + 1, d) }
        }
        return best
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        var t: CGFloat = len2 > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2 : 0
        t = min(max(t, 0), 1)
        return hypot(a.x + t * dx - p.x, a.y + t * dy - p.y)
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
