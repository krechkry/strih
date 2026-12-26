import CoreGraphics
import Foundation

// Shapes of a drawn mask that cross become one shape with one clean outline (iOS 1.6 13, Krystof 2026-12-26: "when two
// shapes cross, take away the points where they overlap and leave a clean outline. So it's clear what the mask is.").
//
// Two steps, both plain numbers (no system geometry), so Android and the Mac can take them over line by line:
// 1. `outline`: the real outline of what the shapes keep together. Every line is cut where another one crosses it, and
//    a piece stays when the mask is on one side of it only.
// 2. `fit`: as few points as show that outline again. The shapes' own points stay, a crossing gets a new one that is a
//    corner (`CropPoint.corner`), and where a Smooth line would run elsewhere than before, a point is added.
//
// What is left in the middle of a ring is a hole, an outline of its own (`CropShape.hole`). Nothing gets filled in.
//
// With keyframes the shapes are merged only when the merged outline has the same points on every keyframe and shows the
// same in between them, too. Two shapes that move against each other stay two.
//
// It works on a picture whose shorter side is 1000, so the numbers below are thousandths of it.
enum CurveMerge {
    /// How far the new line may be from the old one.
    static let tolerance: CGFloat = 4
    /// The same between two keyframes.
    static let between: CGFloat = 9
    /// Points closer than this get in the way of each other under a finger: one goes when the line doesn't need it.
    static let close: CGFloat = 28
    /// A leftover smaller than this (a sliver between two almost equal lines, 20 x 20) is no hole and no shape. Neither is
    /// a loop a Smooth line made at a sharp corner of a stroke, under a hundredth of the shape itself.
    static let sliver: CGFloat = 400
    /// Pieces a side of a Smooth line is measured in.
    static let steps = 16

    /// A closed line as many short straight pieces.
    struct Line {
        var shape: Int
        var region: Int
        var hole: Bool
        var pts: [CGPoint]
        /// Which side of the shape each piece starts on, and whether it starts right at that side's point.
        var side: [Int]
        var own: [Bool]
    }

    /// Where a point of an outline comes from.
    enum From: Hashable {
        case own(shape: Int, index: Int)
        case cross(Int, Int, Int, Int)   // side of one shape, side of the other
        case mid
    }

    struct Vertex {
        var p: CGPoint
        var from: From
    }

    // MARK: The whole of it

    /// The same mask on each of its keyframes (one when it has none), with the shapes that cross merged. nil: nothing
    /// to merge, or it can't be done without changing what is seen. `clean`: this shape's own crossings go too (a stroke
    /// that went past its beginning).
    static func merged(_ frames: [[CropShape]], choppy: Bool, aspect: Double, clean: Int? = nil) -> [[CropShape]]? {
        guard let first = frames.first, !first.isEmpty, frames.allSatisfy({ same(first, $0) }) else { return nil }
        let k = scale(aspect)
        let regions = CropShape.regions(first).filter { !first[$0.outline].open }
        guard !regions.isEmpty else { return nil }
        let lines = frames.map { self.lines($0, regions, choppy: choppy, k) }
        var groups = self.groups(lines[0], regions.count)
        for l in lines.dropFirst() {
            let other = Set(self.groups(l, regions.count))
            groups.removeAll { !other.contains($0) }
        }
        var out = frames
        var gone = Set<Int>()
        var put: [Int: [[CropShape]]] = [:]
        for g in groups {
            guard g.count > 1 || (regions[g[0]].outline == clean && lines.contains { l in crossesItself(l.filter { $0.region == g[0] }) }) else { continue }
            let mine = lines.map { $0.filter { g.contains($0.region) } }
            guard let new = unite(frames, mine, choppy: choppy, k) else { continue }
            let old = g.flatMap { [regions[$0].outline] + regions[$0].holes }
            gone.formUnion(old)
            put[old.min()!] = new
        }
        guard !put.isEmpty else { return nil }
        for f in frames.indices {
            out[f] = frames[f].indices.flatMap { s -> [CropShape] in
                if let new = put[s] { return new[f] }
                return gone.contains(s) ? [] : [frames[f][s]]
            }
        }
        return out
    }

    private static func same(_ a: [CropShape], _ b: [CropShape]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy {
            $0.points.count == $1.points.count && $0.closed == $1.closed && $0.isHole == $1.isHole
                && zip($0.points, $1.points).allSatisfy { $0.isCorner == $1.isCorner }
        }
    }

    private static func scale(_ aspect: Double) -> CGSize {
        let a = min(max(aspect, 0.05), 20)
        return a >= 1 ? CGSize(width: 1000 * a, height: 1000) : CGSize(width: 1000, height: 1000 / a)
    }

    private static func lines(_ shapes: [CropShape], _ regions: [CropShape.Region], choppy: Bool, _ k: CGSize) -> [Line] {
        regions.enumerated().flatMap { n, r in
            ([r.outline] + r.holes).compactMap { s in
                shapes[s].drawn ? line(shapes[s].points, shape: s, region: n, hole: s != r.outline, choppy: choppy, k) : nil
            }
        }
    }

    private static func line(_ points: [CropPoint], shape: Int, region: Int, hole: Bool, choppy: Bool, _ k: CGSize) -> Line {
        let pts = points.map { CGPoint(x: $0.x * k.width, y: $0.y * k.height) }
        let corners = Set(points.indices.filter { points[$0].isCorner })
        var l = Line(shape: shape, region: region, hole: hole, pts: [], side: [], own: [])
        for i in pts.indices {
            for s in 0..<(choppy ? 1 : steps) {
                let p = s == 0 ? pts[i] : CropCurve.point(pts, side: i, along: Double(s) / Double(steps), choppy: false, corners: corners)
                l.pts.append(p)
                l.side.append(i)
                l.own.append(s == 0)
            }
        }
        return l
    }

    // MARK: Who touches whom

    /// The regions that cross, touch or lie in each other, each group sorted.
    private static func groups(_ lines: [Line], _ count: Int) -> [[Int]] {
        var parent = Array(0..<count)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
        for a in 0..<count {
            let la = lines.filter { $0.region == a }
            guard let oa = la.first else { continue }
            for b in (a + 1)..<max(count, a + 1) where root(a) != root(b) {
                let lb = lines.filter { $0.region == b }
                guard let ob = lb.first, box(oa.pts).insetBy(dx: -1, dy: -1).intersects(box(ob.pts)) else { continue }
                if la.contains(where: { x in lb.contains { cross(x.pts, $0.pts) } }) || covers(la, ob.pts[0]) || covers(lb, oa.pts[0]) {
                    parent[root(b)] = root(a)
                }
            }
        }
        var out: [Int: [Int]] = [:]
        for i in 0..<count { out[root(i), default: []].append(i) }
        return out.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    private static func box(_ p: [CGPoint]) -> CGRect {
        var a = p[0], b = p[0]
        for q in p { a.x = min(a.x, q.x); a.y = min(a.y, q.y); b.x = max(b.x, q.x); b.y = max(b.y, q.y) }
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    private static func cross(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
        for i in a.indices {
            let p = a[i], q = a[(i + 1) % a.count]
            for j in b.indices where meet(p, q, b[j], b[(j + 1) % b.count]) != nil { return true }
        }
        return false
    }

    private static func crossesItself(_ lines: [Line]) -> Bool {
        for l in lines {
            let n = l.pts.count
            for i in 0..<n {
                for j in (i + 2)..<max(n, i + 2) where !(i == 0 && j == n - 1) {
                    if meet(l.pts[i], l.pts[i + 1], l.pts[j], l.pts[(j + 1) % n]) != nil { return true }
                }
            }
        }
        return false
    }

    /// Where two pieces cross: how far along each (0...1).
    private static func meet(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> (CGFloat, CGFloat)? {
        if max(a.x, b.x) < min(c.x, d.x) || max(c.x, d.x) < min(a.x, b.x) || max(a.y, b.y) < min(c.y, d.y) || max(c.y, d.y) < min(a.y, b.y) { return nil }
        let rx = b.x - a.x, ry = b.y - a.y, sx = d.x - c.x, sy = d.y - c.y
        let den = rx * sy - ry * sx
        guard abs(den) > 1e-9 * max(1e-9, hypot(rx, ry) * hypot(sx, sy)) else { return nil }
        let gx: CGFloat = c.x - a.x, gy: CGFloat = c.y - a.y
        let t: CGFloat = (gx * sy - gy * sx) / den
        let u: CGFloat = (gx * ry - gy * rx) / den
        let e: CGFloat = 1e-9
        return t >= -e && t <= 1 + e && u >= -e && u <= 1 + e ? (min(max(t, 0), 1), min(max(u, 0), 1)) : nil
    }

    /// `p` is in one of the regions (in its outline, in none of its holes).
    private static func covers(_ lines: [Line], _ p: CGPoint) -> Bool {
        var region = -1, inside = false
        // (a region's outline comes first, its holes after it)
        for l in lines {
            if l.region != region {
                if inside { return true }
                region = l.region
                inside = false
            }
            if l.hole { if inside && winds(l.pts, p) { inside = false } } else { inside = winds(l.pts, p) }
        }
        return inside
    }

    private static func winds(_ pts: [CGPoint], _ p: CGPoint) -> Bool {
        var n = 0
        var a = pts[pts.count - 1]
        for b in pts {
            if a.y <= p.y {
                if b.y > p.y, (b.x - a.x) * (p.y - a.y) - (p.x - a.x) * (b.y - a.y) > 0 { n += 1 }
            } else if b.y <= p.y, (b.x - a.x) * (p.y - a.y) - (p.x - a.x) * (b.y - a.y) < 0 {
                n -= 1
            }
            a = b
        }
        return n != 0
    }

    static func area(_ v: [CGPoint]) -> CGFloat {
        var s: CGFloat = 0
        for i in v.indices { let p = v[i], q = v[(i + 1) % v.count]; s += p.x * q.y - q.x * p.y }
        return s / 2
    }

    // MARK: The outline

    /// The outline of what the lines keep together: the mask lies to the left, so an outline's area is above zero and a
    /// hole's below. nil when the pieces don't join up (then nothing is merged).
    static func outline(_ lines: [Line]) -> [[Vertex]]? {
        // every place gets a number, places closer than a hair the same one
        let hair: CGFloat = 1e-6
        struct Cell: Hashable { var x: Int, y: Int }
        var cells: [Cell: [Int]] = [:]
        var places: [CGPoint] = []
        var from: [From] = []
        func place(_ p: CGPoint, _ f: From) -> Int {
            let cx = Int((p.x / hair).rounded(.down)), cy = Int((p.y / hair).rounded(.down))
            for x in (cx - 1)...(cx + 1) {
                for y in (cy - 1)...(cy + 1) {
                    for i in cells[Cell(x: x, y: y)] ?? [] where hypot(places[i].x - p.x, places[i].y - p.y) <= hair {
                        switch (from[i], f) {
                        case (.mid, _): from[i] = f
                        case (.cross, .own): from[i] = f
                        default: break
                        }
                        return i
                    }
                }
            }
            cells[Cell(x: cx, y: cy), default: []].append(places.count)
            places.append(p)
            from.append(f)
            return places.count - 1
        }

        struct Piece { var a: Int, b: Int, shape: Int, side: Int; var cuts: [(CGFloat, Int)] = [] }
        var pieces: [Piece] = []
        for l in lines {
            let ids = l.pts.indices.map { place(l.pts[$0], l.own[$0] ? .own(shape: l.shape, index: l.side[$0]) : .mid) }
            for i in ids.indices where ids[i] != ids[(i + 1) % ids.count] {
                pieces.append(Piece(a: ids[i], b: ids[(i + 1) % ids.count], shape: l.shape, side: l.side[i]))
            }
        }
        // cut where they cross (sorted by their left end, so only neighbours are looked at)
        let order = pieces.indices.sorted { min(places[pieces[$0].a].x, places[pieces[$0].b].x) < min(places[pieces[$1].a].x, places[pieces[$1].b].x) }
        for (n, i) in order.enumerated() {
            let a = places[pieces[i].a], b = places[pieces[i].b], right = max(a.x, b.x) + hair
            for j in order[(n + 1)...] {
                let c = places[pieces[j].a], d = places[pieces[j].b]
                if min(c.x, d.x) > right { break }
                if min(c.y, d.y) > max(a.y, b.y) + hair || max(c.y, d.y) < min(a.y, b.y) - hair { continue }
                // an end that lies on the other piece (two lines along each other, too)
                func onto(_ id: Int, _ k: Int) {
                    let p = places[id], u = places[pieces[k].a], v = places[pieces[k].b]
                    guard id != pieces[k].a, id != pieces[k].b else { return }
                    let vx: CGFloat = v.x - u.x, vy: CGFloat = v.y - u.y, px: CGFloat = p.x - u.x, py: CGFloat = p.y - u.y
                    let long: CGFloat = hypot(vx, vy)
                    let t: CGFloat = (px * vx + py * vy) / (long * long)
                    let beside: CGFloat = abs(vx * py - vy * px) / long
                    guard t > 0, t < 1, beside <= hair else { return }
                    pieces[k].cuts.append((t, id))
                }
                onto(pieces[j].a, i); onto(pieces[j].b, i); onto(pieces[i].a, j); onto(pieces[i].b, j)
                let shared = pieces[i].a == pieces[j].a || pieces[i].a == pieces[j].b || pieces[i].b == pieces[j].a || pieces[i].b == pieces[j].b
                guard !shared, let (t, u) = meet(a, b, c, d) else { continue }
                let (p, q) = (pieces[i], pieces[j])
                let one = (p.shape, p.side) < (q.shape, q.side)
                let id = place(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
                               one ? .cross(p.shape, p.side, q.shape, q.side) : .cross(q.shape, q.side, p.shape, p.side))
                if id != p.a && id != p.b { pieces[i].cuts.append((t, id)) }
                if id != q.a && id != q.b { pieces[j].cuts.append((u, id)) }
            }
        }
        // the parts with the mask on one side only, running with it on their left
        struct Pair: Hashable { var a: Int, b: Int }
        var seen = Set<Pair>()
        var next: [Int: [Int]] = [:]
        var parts: [Pair] = []
        for p in pieces {
            var ids = [p.a]
            for c in p.cuts.sorted(by: { $0.0 < $1.0 }) where c.1 != ids.last { ids.append(c.1) }
            if ids.last != p.b { ids.append(p.b) }
            for (a, b) in zip(ids, ids.dropFirst()) where seen.insert(Pair(a: min(a, b), b: max(a, b))).inserted {
                let u = places[a], v = places[b], long = hypot(v.x - u.x, v.y - u.y)
                guard long > 0 else { continue }
                let off: CGFloat = min(3e-5, long / 4)
                let nx: CGFloat = -(v.y - u.y) / long * off
                let ny: CGFloat = (v.x - u.x) / long * off
                let m = CGPoint(x: (u.x + v.x) / 2, y: (u.y + v.y) / 2)
                let left = covers(lines, CGPoint(x: m.x + nx, y: m.y + ny)), right = covers(lines, CGPoint(x: m.x - nx, y: m.y - ny))
                guard left != right else { continue }
                let e = left ? Pair(a: a, b: b) : Pair(a: b, b: a)
                next[e.a, default: []].append(parts.count)
                parts.append(e)
            }
        }
        // joined up, always along the same bit of the mask
        var used = [Bool](repeating: false, count: parts.count)
        var out: [[Vertex]] = []
        for s in parts.indices where !used[s] {
            var loop: [Vertex] = []
            var e = s
            while !used[e] {
                used[e] = true
                let a = places[parts[e].a], b = places[parts[e].b]
                loop.append(Vertex(p: a, from: from[parts[e].a]))
                if parts[e].b == parts[s].a { break }
                func turn(_ k: Int) -> CGFloat {
                    let c = places[parts[k].b]
                    let ux = b.x - a.x, uy = b.y - a.y, vx = c.x - b.x, vy = c.y - b.y
                    return atan2(ux * vy - uy * vx, ux * vx + uy * vy)
                }
                guard let n = (next[parts[e].b] ?? []).filter({ !used[$0] }).max(by: { turn($0) < turn($1) }) else { return nil }
                e = n
            }
            if loop.count >= 3, abs(area(loop.map(\.p))) >= sliver { out.append(loop) }
        }
        let biggest = out.map { area($0.map(\.p)) }.max() ?? 0
        return out.filter { let a = area($0.map(\.p)); return a < 0 || a > biggest / 100 }
    }

    // MARK: Few points again

    /// A point of the new outline: how far around the outline it is, on each keyframe.
    private struct Anchor {
        var at: [CGFloat]
        var from: From
        var corner: Bool
    }

    /// An outline walked by its length.
    private struct Track {
        var pts: [CGPoint]
        var from: [CGFloat] = []
        var long: CGFloat = 0

        init(_ p: [CGPoint]) {
            pts = p
            for i in p.indices {
                from.append(long)
                let q = p[(i + 1) % p.count]
                long += hypot(q.x - p[i].x, q.y - p[i].y)
            }
        }

        func at(_ s: CGFloat) -> CGPoint {
            var s = s.truncatingRemainder(dividingBy: long)
            if s < 0 { s += long }
            var lo = 0, hi = pts.count - 1
            while lo < hi { let m = (lo + hi + 1) / 2; if from[m] <= s { lo = m } else { hi = m - 1 } }
            let a = pts[lo], b = pts[(lo + 1) % pts.count], d = hypot(b.x - a.x, b.y - a.y)
            let t = d > 0 ? min((s - from[lo]) / d, 1) : 0
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }

        /// The part from `s` on, `length` long.
        func part(_ s: CGFloat, _ length: CGFloat) -> [CGPoint] {
            var out = [at(s)]
            let from2: [CGFloat] = from + from.map { $0 + long }
            let inside: [CGFloat] = from2.filter { (v: CGFloat) -> Bool in v > s + 1e-6 && v < s + length - 1e-6 }
            out += inside.map(at)
            out.append(at(s + length))
            return out
        }
    }

    private static func unite(_ frames: [[CropShape]], _ lines: [[Line]], choppy: Bool, _ k: CGSize) -> [[CropShape]]? {
        // the same outlines on every keyframe: from the same points and crossings, in the same order
        var loops: [[[Vertex]]] = []
        for l in lines {
            guard let o = outline(l), !o.isEmpty else { return nil }
            let sorted = o.map { ordered($0) }.sorted { $0.name < $1.name }
            loops.append(sorted.map(\.loop))
            if let f = loops.first, loops.count > 1 {
                let a = f.map { ordered($0).name }, b = sorted.map(\.name)
                guard a == b, zip(f, sorted).allSatisfy({ (area($0.map(\.p)) > 0) == (area($1.loop.map(\.p)) > 0) }) else { return nil }
            }
        }
        // (two parts of the outline almost touching: the new lines could, so once more and closer)
        for tolerance in [Self.tolerance, 1.5, 0.4] {
            if let new = shapes(loops, frames, lines, choppy: choppy, k, tolerance),
               shows(new, frames, lines, choppy: choppy, k, tolerance * 2.2) { return new }
        }
        return nil
    }

    private static func shapes(_ loops: [[[Vertex]]], _ frames: [[CropShape]], _ lines: [[Line]], choppy: Bool, _ k: CGSize,
                               _ tolerance: CGFloat) -> [[CropShape]]? {
        var made: [(hole: Bool, points: [[CropPoint]])] = []
        for n in loops[0].indices {
            let mine = loops.map { $0[n] }
            let points = fit(mine, frames, choppy: choppy, k, tolerance)
            guard points[0].count >= 3 else { return nil }
            made.append((area(mine[0].map(\.p)) < 0, points))
        }
        // outlines from the biggest, each with the holes in it
        let size = { (n: Int) in abs(area(loops[0][n].map(\.p))) }
        let outer = made.indices.filter { !made[$0].hole }.sorted { size($0) > size($1) }
        guard !outer.isEmpty else { return nil }
        var row: [Int] = []
        for o in outer {
            row.append(o)
            for h in made.indices where made[h].hole {
                let place = inner(loops[0][h])
                let around = outer.filter { (n: Int) -> Bool in winds(loops[0][n].map(\.p), place) }
                // (the smallest one around it; the row is sorted from the biggest)
                if around.last == o { row.append(h) }
            }
        }
        guard row.count == made.count else { return nil }
        let first = lines[0][0].shape
        return frames.indices.map { f in
            row.enumerated().map { place, n -> CropShape in
                var s = CropShape(points: made[n].points[f], closed: true)
                if place == 0 { s.extra = frames[f][first].extra }
                if made[n].hole { s.hole = true }
                return s
            }
        }
    }

    /// A place just inside a hole, next to its line.
    private static func inner(_ h: [Vertex]) -> CGPoint {
        let a = h[0].p, b = h[1].p, long: CGFloat = max(hypot(b.x - a.x, b.y - a.y), 1e-6)
        let k: CGFloat = min(3e-5, long / 4) / long
        let x: CGFloat = (a.x + b.x) / 2 + (b.y - a.y) * k
        let y: CGFloat = (a.y + b.y) / 2 - (b.x - a.x) * k
        return CGPoint(x: x, y: y)
    }

    /// The loop turned to a start that is the same on every keyframe, and what it is made of.
    private static func ordered(_ loop: [Vertex]) -> (loop: [Vertex], name: String) {
        let named = loop.indices.filter { loop[$0].from != .mid }
        guard !named.isEmpty else { return (loop, "") }
        let names = named.map { "\(loop[$0].from)" }
        let start = names.indices.min { a, b in
            for i in names.indices {
                let x = names[(a + i) % names.count], y = names[(b + i) % names.count]
                if x != y { return x < y }
            }
            return false
        }!
        let n = named[start]
        return (Array(loop[n...] + loop[..<n]), names.indices.map { names[(start + $0) % names.count] }.joined(separator: " "))
    }

    private static func fit(_ loops: [[Vertex]], _ frames: [[CropShape]], choppy: Bool, _ k: CGSize, _ tolerance: CGFloat) -> [[CropPoint]] {
        let tracks = loops.map { Track($0.map(\.p)) }
        // where the line breaks at a point
        func bend(_ f: Int, _ i: Int) -> CGFloat {
            let v = loops[f], a = v[(i - 1 + v.count) % v.count].p, b = v[i].p, c = v[(i + 1) % v.count].p
            let ux = b.x - a.x, uy = b.y - a.y, vx = c.x - b.x, vy = c.y - b.y
            return abs(atan2(ux * vy - uy * vx, ux * vx + uy * vy))
        }
        let spots = loops.map { l in l.indices.filter { l[$0].from != .mid } }
        var anchors: [Anchor] = spots[0].indices.map { n in
            let from = loops[0][spots[0][n]].from
            var corner = false
            for f in loops.indices {
                switch from {
                case .own(let s, let i): corner = corner || frames[f][s].points[i].isCorner || (!choppy && bend(f, spots[f][n]) > 0.6)
                default: corner = corner || choppy || bend(f, spots[f][n]) > 0.25
                }
            }
            return Anchor(at: loops.indices.map { tracks[$0].from[spots[$0][n]] }, from: from, corner: corner)
        }

        func gap(_ i: Int, _ f: Int) -> CGFloat {
            let a = anchors[i].at[f], b = anchors[(i + 1) % anchors.count].at[f]
            return anchors.count == 1 ? tracks[f].long : (b - a + tracks[f].long).truncatingRemainder(dividingBy: tracks[f].long)
        }
        /// How far side `i` of the new line is from the old one.
        func off(_ i: Int) -> CGFloat {
            var worst: CGFloat = 0
            for f in tracks.indices {
                let pts = anchors.map { tracks[f].at($0.at[f]) }, corners = Set(anchors.indices.filter { anchors[$0].corner })
                let was = tracks[f].part(anchors[i].at[f], gap(i, f))
                let now = (0...steps).map { CropCurve.point(pts, side: i, along: Double($0) / Double(steps), choppy: choppy, corners: corners) }
                worst = max(worst, apart(was, now), apart(now, was))
            }
            return worst
        }
        func reach(_ i: Int) -> CGFloat { tracks.indices.map { gap(i, $0) }.max() ?? 0 }

        // a point right beside a corner pulls a Smooth line out of shape and is hard to hit: it goes, the next step puts
        // one back where the line needs it
        if !choppy {
            var i = 0
            while i < anchors.count, anchors.count > 3 {
                let n = anchors.count, a = (i - 1 + n) % n, b = (i + 1) % n
                if !anchors[i].corner, case .own = anchors[i].from {
                    let (before, after) = (reach(a), reach(i))
                    if (anchors[a].corner && before < 0.5 * after) || (anchors[b].corner && after < 0.5 * before) { anchors.remove(at: i); continue }
                }
                i += 1
            }
        }
        // a point where the line is off, in the longer side of the two when a long one meets a short one
        var tries = 0
        while anchors.count < 120, tries < 200 {
            tries += 1
            let n = anchors.count
            guard let bad = (0..<n).map({ (off($0), $0) }).filter({ $0.0 > tolerance }).max(by: { $0.0 < $1.0 }) else { break }
            var side = bad.1
            let a = (side - 1 + n) % n, b = (side + 1) % n
            if !anchors[side].corner, reach(a) > 1.6 * reach(side) { side = a }
            if !anchors[b].corner, reach(b) > 1.6 * reach(bad.1), reach(b) > reach(side) { side = b }
            let mid = Anchor(at: tracks.indices.map { (anchors[side].at[$0] + gap(side, $0) / 2).truncatingRemainder(dividingBy: tracks[$0].long) },
                             from: .mid, corner: false)
            anchors.insert(mid, at: side + 1)
        }
        // too close to each other for a finger: without one of them when the line stays
        var i = 0
        while i < anchors.count, anchors.count > 3 {
            let n = anchors.count
            guard reach(i) < close else { i += 1; continue }
            func weight(_ a: Anchor) -> Int { a.corner ? 2 : a.from == .mid ? 0 : 1 }
            // (almost on top of each other: a little more is allowed)
            let most = reach(i) < close / 2 ? tolerance * 2 : tolerance
            let pair = [i, (i + 1) % n].sorted { weight(anchors[$0]) < weight(anchors[$1]) }
            var dropped = false
            for d in pair {
                let was = anchors
                anchors.remove(at: d)
                let m = anchors.count
                let beside: [Int] = [d - 2, d - 1, d, d + 1].map { (side: Int) -> Int in ((side % m) + m) % m }
                if beside.allSatisfy({ (side: Int) -> Bool in off(side) <= most }) { dropped = true; break }
                anchors = was
            }
            if dropped { i = max(0, i - 2) } else { i += 1 }
        }
        return frames.indices.map { f in
            anchors.map { a in
                if case .own(let s, let i) = a.from {
                    var p = frames[f][s].points[i]
                    p.corner = a.corner ? true : nil
                    return p
                }
                let q = tracks[f].at(a.at[f])
                var p = CropPoint(x: Double(q.x / k.width), y: Double(q.y / k.height))
                if a.corner { p.corner = true }
                return p
            }
        }
    }

    /// The most a point of `a` is away from the line `b`.
    private static func apart(_ a: [CGPoint], _ b: [CGPoint], around: Bool = false) -> CGFloat {
        var worst: CGFloat = 0
        for p in a {
            var best = CGFloat.infinity
            for i in 0..<(around ? b.count : b.count - 1) {
                best = min(best, CurveMask.segmentDistance(p, b[i], b[(i + 1) % b.count]))
                if best <= worst { break }
            }
            worst = max(worst, best)
        }
        return worst
    }

    // MARK: It still shows the same

    /// The merged shapes keep the same part of the picture as before, on the keyframes and between them.
    private static func shows(_ new: [[CropShape]], _ old: [[CropShape]], _ lines: [[Line]], choppy: Bool, _ k: CGSize, _ far: CGFloat) -> Bool {
        let used = Set(lines[0].map(\.shape)), regions = CropShape.regions(old[0]).filter { used.contains($0.outline) }
        func check(_ a: [CropShape], _ b: [CropShape], _ far: CGFloat) -> Bool {
            guard let was = outline(self.lines(a, regions, choppy: choppy, k)),
                  let now = outline(self.lines(b, CropShape.regions(b), choppy: choppy, k)), was.count == now.count else { return false }
            let (x, y) = (was.map { $0.map(\.p) }, now.map { $0.map(\.p) })
            func near(_ u: [[CGPoint]], _ v: [[CGPoint]]) -> Bool {
                u.allSatisfy { p in v.contains { (area(p) > 0) == (area($0) > 0) && apart(p, $0, around: true) <= far } }
            }
            return near(x, y) && near(y, x)
        }
        for f in old.indices where !check(old[f], new[f], far) { return false }
        for f in old.indices.dropFirst() {
            for t in [0.25, 0.5, 0.75] where !check(CropShape.mix(old[f - 1], old[f], t), CropShape.mix(new[f - 1], new[f], t), between) { return false }
        }
        return true
    }
}
