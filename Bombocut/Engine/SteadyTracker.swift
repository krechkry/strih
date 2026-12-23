import Foundation

// Measuring the camera's motion from the picture (iOS 1.6 01).
//
// Not frame to frame like before (small errors add up and Locked slowly slides away): a few hundred points are
// picked on one frame (a "key") and found again in every following frame against how they looked on the key itself.
// The error stays as small after ten seconds as after one frame. When the camera turns away from them, the current
// frame becomes the next key.
//
// One move with perspective is fitted to the points. Things moving in the shot disagree with it and are left out, and
// a point that kept disagreeing before counts for less from then on.

/// A gray picture as floats (row 0 on top), with its half, quarter and eighth sizes.
final class GrayPyramid {
    struct Level {
        let w: Int, h: Int
        let px: UnsafeMutablePointer<Float>
    }

    let levels: [Level]
    var w: Int { levels[0].w }
    var h: Int { levels[0].h }

    init(w: Int, h: Int) {
        var out: [Level] = []
        var lw = w, lh = h
        while out.count < 4, out.isEmpty || min(lw, lh) >= 40 {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: lw * lh)
            p.initialize(repeating: 0, count: lw * lh)
            out.append(Level(w: lw, h: lh, px: p))
            lw /= 2
            lh /= 2
        }
        levels = out
    }

    deinit { for l in levels { l.px.deallocate() } }

    /// The smaller sizes, from the full one.
    func shrink() {
        for k in 1..<max(levels.count, 1) {
            let a = levels[k - 1], b = levels[k]
            for y in 0..<b.h {
                let r0 = a.px + (2 * y) * a.w, r1 = r0 + a.w, o = b.px + y * b.w
                for x in 0..<b.w { o[x] = (r0[2 * x] + r0[2 * x + 1] + r1[2 * x] + r1[2 * x + 1]) * 0.25 }
            }
        }
    }

    /// Stretches flat footage (LOG, fog, dusk) to full contrast. `low`, `high`: the darkest and brightest that count,
    /// eased over time so the picture doesn't pump.
    func stretch(_ range: inout (low: Float, high: Float)?) {
        let l = levels[0]
        var bins = [Int](repeating: 0, count: 256)
        var n = 0
        var y = 0
        while y < l.h {
            let r = l.px + y * l.w
            var x = 0
            while x < l.w { bins[min(max(Int(r[x]), 0), 255)] += 1; n += 1; x += 3 }
            y += 3
        }
        func at(_ f: Double) -> Float {
            var c = 0
            for i in 0..<256 { c += bins[i]; if Double(c) >= f * Double(n) { return Float(i) } }
            return 255
        }
        let lo = at(0.01), hi = max(at(0.99), lo + 12)
        if let r = range { range = (r.low + (lo - r.low) * 0.1, r.high + (hi - r.high) * 0.1) } else { range = (lo, hi) }
        guard let r = range else { return }
        let gain = min(max(200 / max(r.high - r.low, 1), 1), 8), low = r.low
        for i in 0..<(l.w * l.h) { l.px[i] = (l.px[i] - low) * gain }
    }
}

final class SteadyTracker {
    struct Step {
        var move: Mat3       // how the picture moved since the frame before
        var sure: Double     // 0...1
        var cut: Bool        // another shot starts here
    }

    /// Window of a point: 16 x 16 pixels.
    private static let side = 16
    private static let area = side * side

    private struct Point {
        var x: Float, y: Float               // pixels on the key
        var weight: Float                    // how well it went with the camera so far
        var hxx: Float, hxy: Float, hyy: Float   // inverse of the window's gradients
        var spread: Float                    // contrast of the window
        var nx: Float, ny: Float             // where it is on the last frame
        var seen: Bool                       // found on the last frame
        var good: Bool                       // and agreed with the camera
    }

    let w: Int, h: Int
    private let basis: StabBasis
    private var last: GrayPyramid?, spare: GrayPyramid?
    private var range: (low: Float, high: Float)?

    // the key
    private var points: [Point] = []
    private var looks: UnsafeMutablePointer<Float>       // point windows: look, x slope, y slope
    private let most: Int
    private var fromKey = Mat3.identity                  // key -> last frame
    private var speed = Mat3.identity                    // the last frame's move
    private var trusted = false                          // the last move was measured
    private var started = 0                              // points of the key that went along on its first frame
    private var fresh = true                             // nothing was measured against the key yet
    private(set) var keys = 0

    init(w: Int, h: Int) {
        self.w = w
        self.h = h
        basis = StabBasis(aspect: Double(w) / Double(h))
        most = 640
        looks = UnsafeMutablePointer<Float>.allocate(capacity: most * Self.area * 3)
        looks.initialize(repeating: 0, count: most * Self.area * 3)
    }

    deinit { looks.deallocate() }

    // MARK: Places (pixels, y down) <-> picture heights from the middle, y up

    @inline(__always) private func unit(_ x: Float, _ y: Float) -> (x: Double, y: Double) {
        ((Double(x) + 0.5 - Double(w) / 2) / Double(h), (Double(h) / 2 - Double(y) - 0.5) / Double(h))
    }

    @inline(__always) private func pixel(_ p: (x: Double, y: Double)) -> SIMD2<Float> {
        SIMD2(Float(p.x * Double(h) + Double(w) / 2 - 0.5), Float(Double(h) / 2 - p.y * Double(h) - 0.5))
    }

    /// The next frame: `fill` writes its gray picture (0...255, w x h, row 0 on top). `cut`: known to be another shot.
    func next(cut: Bool = false, fill: (UnsafeMutablePointer<Float>) -> Void) -> Step {
        let cur = spare ?? GrayPyramid(w: w, h: h)
        spare = nil
        fill(cur.levels[0].px)
        if cut { range = nil }
        cur.stretch(&range)
        cur.shrink()
        defer { spare = last; last = cur }
        guard let prev = last, !cut else {
            newKey(cur)
            speed = .identity
            trusted = false
            return Step(move: .identity, sure: last == nil ? 1 : 1, cut: last != nil)
        }

        // 1. roughly, from the frame before
        guard let rough = frameToFrame(prev, cur) else {
            if looksLikeCut(prev, cur) {
                range = nil
                newKey(cur)
                speed = .identity
                trusted = false
                return Step(move: .identity, sure: 1, cut: true)
            }
            // nothing to hold on to (a very blurred or dark frame): carry on from here
            newKey(cur)
            let m = trusted ? speed : .identity
            trusted = false
            return Step(move: m, sure: 0, cut: false)
        }

        // 2. exactly, against the key
        let guess = rough.move.times(fromKey)
        let found = findKeyPoints(cur, guess)
        let fit = fitMove(found, guess)
        var move = rough.move
        var sure = rough.sure * 0.6
        var renew = true
        if let f = fit, f.count >= 14 {
            move = f.move.times(fromKey.inverse)
            sure = min(1, Double(f.count) / 60) * min(1, 0.35 + f.share)
            fromKey = f.move
            // the key wears out: too few of its points left, or they no longer move as one (the camera went elsewhere)
            if fresh { started = f.count; fresh = false }
            renew = f.count < min(40, started * 6 / 10) || Double(f.count) < 0.45 * Double(started) || f.off > 1.1 / Double(h)
        }
        if renew { newKey(cur, carrying: fit != nil) }
        speed = move
        trusted = true
        return Step(move: move, sure: sure, cut: false)
    }

    // MARK: The key

    /// Picks the points of a new key: the strongest corner in each cell of a grid.
    private func newKey(_ g: GrayPyramid, carrying: Bool = false) {
        // points that were going their own way: what is near them starts with less say
        var bad: [(SIMD2<Float>, Float)] = []
        if carrying {
            for p in points where p.seen { bad.append((SIMD2(p.nx, p.ny), p.weight)) }
        }
        let img = g.levels[0]
        let cols = w >= h ? 32 : max(12, 32 * w / h), rows = min(most / cols, max(8, Int((Double(cols) * Double(h) / Double(w)).rounded())))
        let cw = Double(w) / Double(cols), ch = Double(h) / Double(rows)
        let margin = Self.side / 2 + 3
        var best = [(x: Int, y: Int, s: Float)](repeating: (0, 0, 0), count: cols * rows)
        best.withUnsafeMutableBufferPointer { best in
            let b = UncheckedBox(best)
            DispatchQueue.concurrentPerform(iterations: rows) { gy in
                let y0 = max(margin, Int(Double(gy) * ch)), y1 = min(h - margin, Int(Double(gy + 1) * ch))
                guard y1 > y0 else { return }
                // sums of the slopes over 7 x 7, walked over the whole row of cells
                let W = w
                var xx = [Float](repeating: 0, count: W), xy = xx, yy = xx
                for y in stride(from: y0, to: y1, by: 2) {
                    for x in 0..<W { xx[x] = 0; xy[x] = 0; yy[x] = 0 }
                    for dy in -3...3 {
                        let r = img.px + (y + dy) * W
                        xx.withUnsafeMutableBufferPointer { xx in xy.withUnsafeMutableBufferPointer { xy in yy.withUnsafeMutableBufferPointer { yy in
                            for x in 1..<(W - 1) {
                                let ix = r[x + 1] - r[x - 1], iy = r[x + W] - r[x - W]
                                xx[x] += ix * ix
                                xy[x] += ix * iy
                                yy[x] += iy * iy
                            }
                        } } }
                    }
                    var sx: Float = 0, sm: Float = 0, sy: Float = 0
                    for x in (margin - 3)...(margin + 3) { sx += xx[x]; sm += xy[x]; sy += yy[x] }
                    var x = margin
                    while x < W - margin {
                        // the weaker of the two directions: high only on real corners
                        let tr = (sx + sy) / 2, df = (sx - sy) / 2
                        let s = tr - (df * df + sm * sm).squareRoot()
                        let gx = min(cols - 1, Int(Double(x) / cw))
                        if s > b.value[gy * cols + gx].s { b.value[gy * cols + gx] = (x, y, s) }
                        sx += xx[x + 4] - xx[x - 3]
                        sm += xy[x + 4] - xy[x - 3]
                        sy += yy[x + 4] - yy[x - 3]
                        x += 1
                    }
                }
            }
        }
        let strengths = best.map(\.s).sorted()
        // on a contrasty picture nothing under a hundredth of a good corner, and never plain noise
        let good = strengths[strengths.count * 9 / 10]
        let floor = max(good * 0.008, 250)
        points.removeAll(keepingCapacity: true)
        for c in best where c.s > floor && points.count < most {
            var p = Point(x: Float(c.x), y: Float(c.y), weight: 0.6, hxx: 0, hxy: 0, hyy: 0, spread: 1,
                          nx: Float(c.x), ny: Float(c.y), seen: true, good: true)
            if !bad.isEmpty {
                var near: Float = 0, sum: Float = 0
                for (q, k) in bad {
                    let d = q - SIMD2(p.x, p.y)
                    let r = d.x * d.x + d.y * d.y
                    if r < 3600 { let u = 1 / (r + 100); near += u; sum += u * k }
                }
                if near > 0 { p.weight = sum / near }
            }
            if remember(&p, points.count, img) { points.append(p) }
        }
        started = points.count
        fresh = true
        fromKey = .identity
        keys += 1
    }

    /// How the point's window looks on the key, and its slopes.
    private func remember(_ p: inout Point, _ i: Int, _ img: GrayPyramid.Level) -> Bool {
        let look = looks + i * Self.area * 3, gx = look + Self.area, gy = gx + Self.area
        let x0 = Int(p.x) - Self.side / 2, y0 = Int(p.y) - Self.side / 2
        var mean: Float = 0, mx: Float = 0, my: Float = 0
        for y in 0..<Self.side {
            let r = img.px + (y0 + y) * img.w + x0
            for x in 0..<Self.side {
                let k = y * Self.side + x
                look[k] = r[x]
                gx[k] = (r[x + 1] - r[x - 1]) / 2
                gy[k] = (r[x + img.w] - r[x - img.w]) / 2
                mean += look[k]; mx += gx[k]; my += gy[k]
            }
        }
        let n = Float(Self.area)
        mean /= n; mx /= n; my /= n
        var xx: Float = 0, xy: Float = 0, yy: Float = 0, vv: Float = 0
        for k in 0..<Self.area {
            look[k] -= mean; gx[k] -= mx; gy[k] -= my
            xx += gx[k] * gx[k]; xy += gx[k] * gy[k]; yy += gy[k] * gy[k]; vv += look[k] * look[k]
        }
        let det = xx * yy - xy * xy
        guard det > 1e-2, vv > 1 else { return false }
        p.hxx = yy / det; p.hxy = -xy / det; p.hyy = xx / det
        p.spread = (vv / n).squareRoot()
        return true
    }

    // MARK: Frame to frame

    /// A few of the points followed from the frame before (through the small sizes first, so big moves are found),
    /// and the one move most of them agree on.
    private func frameToFrame(_ a: GrayPyramid, _ b: GrayPyramid) -> (move: Mat3, sure: Double)? {
        let first = frameToFrame(a, b, start: trusted ? speed : .identity)
        if let f = first, f.sure > 0.55 { return f }
        // a jolt the other way: look for the whole picture first
        guard let s = shifted(a, b) else { return first }
        let second = frameToFrame(a, b, start: s.move)
        guard let f = first else { return second }
        return (second?.sure ?? 0) > f.sure ? second : f
    }

    /// The shift that lays the smallest pictures over each other best, and how alike they are then (0...1).
    private func shifted(_ a: GrayPyramid, _ b: GrayPyramid) -> (move: Mat3, alike: Double)? {
        guard let A = a.levels.last, let B = b.levels.last, A.w > 24, A.h > 24 else { return nil }
        let w = A.w, h = A.h, rx = w * 45 / 100, ry = h * 45 / 100
        func alike(_ dx: Int, _ dy: Int, _ skip: Int) -> Double {
            let x0 = max(0, -dx), x1 = min(w, w - dx), y0 = max(0, -dy), y1 = min(h, h - dy)
            var n = 0.0, sa = 0.0, sb = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
            for y in stride(from: y0, to: y1, by: skip) {
                let p = A.px + y * w, q = B.px + (y + dy) * w + dx
                for x in stride(from: x0, to: x1, by: skip) {
                    let u = Double(p[x]), v = Double(q[x])
                    n += 1; sa += u; sb += v; aa += u * u; bb += v * v; ab += u * v
                }
            }
            let va = aa - sa * sa / n, vb = bb - sb * sb / n
            return va > 1 && vb > 1 ? (ab - sa * sb / n) / (va * vb).squareRoot() : 0
        }
        let cols = Array(stride(from: -rx, through: rx, by: 3))
        var tops = [(v: Double, x: Int, y: Int)](repeating: (-1, 0, 0), count: cols.count)
        tops.withUnsafeMutableBufferPointer { t in
            let o = UncheckedBox(t)
            DispatchQueue.concurrentPerform(iterations: cols.count) { k in
                for y in stride(from: -ry, through: ry, by: 3) {
                    // (a little less for bigger shifts: with less picture in common a match says less)
                    let v = alike(cols[k], y, 3) - 0.1 * (abs(Double(cols[k])) / Double(w) + abs(Double(y)) / Double(h))
                    if v > o.value[k].v { o.value[k] = (v, cols[k], y) }
                }
            }
        }
        guard let top = tops.max(by: { $0.v < $1.v }) else { return nil }
        var best = (v: alike(top.x, top.y, 1), x: top.x, y: top.y)
        for dy in -2...2 { for dx in -2...2 {
            let v = alike(top.x + dx, top.y + dy, 1)
            if v > best.v { best = (v, top.x + dx, top.y + dy) }
        } }
        let k = Double(self.w) / Double(w) / Double(self.h)
        return (Mat3(c: Double(best.x) * k, f: -Double(best.y) * k), best.v)
    }

    private func frameToFrame(_ a: GrayPyramid, _ b: GrayPyramid, start: Mat3) -> (move: Mat3, sure: Double)? {
        var idx = points.indices.filter { points[$0].seen && points[$0].good }
        if idx.count < 60 { idx = points.indices.filter { points[$0].seen } }
        guard idx.count >= 8 else { return nil }
        let want = 260
        if idx.count > want { let s = Double(idx.count) / Double(want); idx = (0..<want).map { idx[Int(Double($0) * s)] } }
        var got = [SIMD2<Float>](repeating: SIMD2(.nan, .nan), count: idx.count)
        got.withUnsafeMutableBufferPointer { out in
            let o = UncheckedBox(out)
            Self.spread(idx.count) { k in
                let p = points[idx[k]]
                let from = SIMD2(p.nx, p.ny)
                let g = pixel({ let u = unit(p.nx, p.ny); return start.apply(u.x, u.y) }()) - from
                if let d = Self.follow(from, a, b, start: g) { o.value[k] = from + d }
            }
        }
        var pairs: [Pair] = []
        for (k, i) in idx.enumerated() where got[k].x.isFinite {
            let p = points[i]
            pairs.append(Pair(a: unit(p.nx, p.ny), b: unit(got[k].x, got[k].y), w: Double(p.weight), id: i))
        }
        guard pairs.count >= 8, let first = agree(pairs), let f = fitMove(pairs, first) else { return nil }
        let share = Double(f.count) / Double(idx.count)
        guard f.count >= 8, share > 0.18 else { return nil }
        return (f.move, min(1, Double(f.count) / 80) * min(1, 0.3 + share))
    }

    struct Pair {
        var a: (x: Double, y: Double)
        var b: (x: Double, y: Double)
        var w: Double
        var id: Int
    }

    /// The shift, turn and zoom most pairs agree on (tried from many random twos).
    private func agree(_ p: [Pair]) -> Mat3? {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(p.count)) }
        let tol = 2.2 / Double(h), t2 = tol * tol
        var best = 0.0
        var out: Mat3?
        for _ in 0..<180 {
            let i = rnd(), j = rnd()
            let dx = p[j].a.x - p[i].a.x, dy = p[j].a.y - p[i].a.y
            let q = dx * dx + dy * dy
            if q < 0.01 { continue }
            let ex = p[j].b.x - p[i].b.x, ey = p[j].b.y - p[i].b.y
            let a = (dx * ex + dy * ey) / q, b = (dx * ey - dy * ex) / q
            let s = a * a + b * b
            if s < 0.6 || s > 1.6 { continue }
            let tx = p[i].b.x - a * p[i].a.x + b * p[i].a.y, ty = p[i].b.y - b * p[i].a.x - a * p[i].a.y
            var score = 0.0
            for r in p {
                let rx = a * r.a.x - b * r.a.y + tx - r.b.x, ry = b * r.a.x + a * r.a.y + ty - r.b.y
                let e = rx * rx + ry * ry
                if e < t2 { score += r.w * (1 - e / t2) }
            }
            if score > best { best = score; out = Mat3(a: a, b: -b, c: tx, d: b, e: a, f: ty) }
        }
        return out
    }

    /// Where a point of `a` went in `b` (Lucas-Kanade through the picture's sizes, brightness changes ignored).
    static func follow(_ p: SIMD2<Float>, _ a: GrayPyramid, _ b: GrayPyramid, start: SIMD2<Float>) -> SIMD2<Float>? {
        let s = side, wide = s + 2
        var d = start
        var ok = false
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: wide * wide + area * 4) { buf -> SIMD2<Float>? in
            let big = buf.baseAddress!, val = big + wide * wide, gx = val + area, gy = gx + area, cur = gy + area
            for level in stride(from: a.levels.count - 1, through: 0, by: -1) {
                let k = 1 / Float(1 << level)
                let A = a.levels[level], B = b.levels[level]
                let c = SIMD2((p.x + 0.5) * k - 0.5, (p.y + 0.5) * k - 0.5)
                var e = d * k
                guard patch(A, c.x - Float(s / 2) - 1, c.y - Float(s / 2) - 1, wide, wide, big) else {
                    if level == 0 { return nil }
                    continue
                }
                var mv: Float = 0, mx: Float = 0, my: Float = 0
                for y in 0..<s {
                    let r = big + (y + 1) * wide + 1
                    for x in 0..<s {
                        let i = y * s + x
                        val[i] = r[x]
                        gx[i] = (r[x + 1] - r[x - 1]) / 2
                        gy[i] = (r[x + wide] - r[x - wide]) / 2
                        mv += val[i]; mx += gx[i]; my += gy[i]
                    }
                }
                let n = Float(area)
                mv /= n; mx /= n; my /= n
                var xx: Float = 0, xy: Float = 0, yy: Float = 0, vv: Float = 0
                for i in 0..<area {
                    val[i] -= mv; gx[i] -= mx; gy[i] -= my
                    xx += gx[i] * gx[i]; xy += gx[i] * gy[i]; yy += gy[i] * gy[i]; vv += val[i] * val[i]
                }
                let det = xx * yy - xy * xy
                if det < 1 { if level == 0 { return nil }; continue }
                ok = false
                for _ in 0..<(level == 0 ? 8 : 12) {
                    guard patch(B, c.x + e.x - Float(s / 2), c.y + e.y - Float(s / 2), s, s, cur) else { break }
                    ok = true
                    let g = slopes(val, cur, gx, gy)
                    let ux = (yy * g.x - xy * g.y) / det, uy = (xx * g.y - xy * g.x) / det
                    e += SIMD2(ux, uy)
                    if ux * ux + uy * uy < 0.0004 { break }
                }
                if level == 0 {
                    guard ok, patch(B, c.x + e.x - Float(s / 2), c.y + e.y - Float(s / 2), s, s, cur) else { return nil }
                    var m: Float = 0
                    for i in 0..<area { m += cur[i] }
                    m /= n
                    var off: Float = 0
                    for i in 0..<area { let q = cur[i] - m - val[i]; off += q * q }
                    if off > 0.6 * vv + 12 * n { return nil }
                }
                d = e / k
            }
            guard d.x.isFinite, d.y.isFinite, abs(d.x) < Float(a.w) / 2, abs(d.y) < Float(a.h) / 2 else { return nil }
            return d
        }
    }

    @inline(__always) private static func slopes(_ val: UnsafePointer<Float>, _ cur: UnsafePointer<Float>, _ gx: UnsafePointer<Float>,
                                                 _ gy: UnsafePointer<Float>) -> SIMD2<Float> {
        var sx = SIMD8<Float>.zero, sy = SIMD8<Float>.zero
        var i = 0
        while i < area {
            // the slopes have no average, so a change of brightness falls out by itself
            let q = load(val + i) - load(cur + i)
            sx += q * load(gx + i)
            sy += q * load(gy + i)
            i += 8
        }
        return SIMD2(sx.sum(), sy.sum())
    }

    @inline(__always) private static func load(_ p: UnsafePointer<Float>) -> SIMD8<Float> {
        UnsafeRawPointer(p).loadUnaligned(as: SIMD8<Float>.self)
    }

    /// A window of the picture from a place between pixels; false when it reaches out of the picture.
    @inline(__always) private static func patch(_ l: GrayPyramid.Level, _ x: Float, _ y: Float, _ nw: Int, _ nh: Int,
                                                _ out: UnsafeMutablePointer<Float>) -> Bool {
        guard x >= 0, y >= 0, x < 1e6, y < 1e6 else { return false }
        let x0 = Int(x), y0 = Int(y)
        guard x0 + nw + 1 <= l.w, y0 + nh + 1 <= l.h else { return false }
        let fx = x - Float(x0), fy = y - Float(y0)
        let a = (1 - fx) * (1 - fy), b = fx * (1 - fy), c = (1 - fx) * fy, d = fx * fy
        for j in 0..<nh {
            let r = l.px + (y0 + j) * l.w + x0, q = r + l.w, o = out + j * nw
            var i = 0
            while i + 8 <= nw {
                let v = load(r + i) * a + load(r + i + 1) * b + load(q + i) * c + load(q + i + 1) * d
                UnsafeMutableRawPointer(o + i).storeBytes(of: v, as: SIMD8<Float>.self)
                i += 8
            }
            while i < nw { o[i] = r[i] * a + r[i + 1] * b + q[i] * c + q[i + 1] * d; i += 1 }
        }
        return true
    }

    // MARK: Against the key

    /// Every point of the key looked up in the frame around where `guess` puts it, against its look on the key.
    private func findKeyPoints(_ g: GrayPyramid, _ guess: Mat3) -> [Pair] {
        let img = g.levels[0]
        let n = points.count
        points.withUnsafeMutableBufferPointer { ps in
            let pts = UncheckedBox(ps)
            Self.spread(n) { i in
                var p = pts.value[i]
                p.seen = false
                defer { pts.value[i] = p }
                let u = unit(p.x, p.y)
                let at = pixel(guess.apply(u.x, u.y))
                // how the window is turned and stretched by now
                let hx = pixel({ let v = unit(p.x + 1, p.y); return guess.apply(v.x, v.y) }()) - at
                let hy = pixel({ let v = unit(p.x, p.y + 1); return guess.apply(v.x, v.y) }()) - at
                let half = Float(Self.side / 2)
                guard at.x > half + 2, at.y > half + 2, at.x < Float(w) - half - 3, at.y < Float(h) - half - 3 else { return }
                let look = looks + i * Self.area * 3, gx = look + Self.area, gy = gx + Self.area
                let plain = abs(hx.x - 1) + abs(hx.y) + abs(hy.x) + abs(hy.y - 1) < 0.006
                withUnsafeTemporaryAllocation(of: Float.self, capacity: Self.area) { buf in
                    let cur = buf.baseAddress!
                    var e = SIMD2<Float>(0, 0)
                    var gain: Float = 1
                    var off: Float = .infinity
                    for turn in 0..<8 {
                        let c = at + e
                        if plain {
                            guard Self.patch(img, c.x - half, c.y - half, Self.side, Self.side, cur) else { return }
                        } else {
                            guard Self.turned(img, c, hx, hy, cur) else { return }
                        }
                        var mean: Float = 0
                        for k in 0..<Self.area { mean += cur[k] }
                        mean /= Float(Self.area)
                        var vv: Float = 0
                        for k in 0..<Self.area { cur[k] -= mean; vv += cur[k] * cur[k] }
                        if turn == 0 { gain = min(max(p.spread / max((vv / Float(Self.area)).squareRoot(), 0.5), 0.5), 2.5) }
                        off = 0
                        for k in 0..<Self.area { cur[k] *= gain; let q = cur[k] - look[k]; off += q * q }
                        let s = Self.slopes(look, cur, gx, gy)
                        let ux = p.hxx * s.x + p.hxy * s.y, uy = p.hxy * s.x + p.hyy * s.y
                        // the step is in the key's window: turned and stretched like it
                        let step = hx * ux + hy * uy
                        e += step
                        if step.x * step.x + step.y * step.y < 0.0001 { break }
                        if e.x * e.x + e.y * e.y > 36 { return }
                    }
                    // it still looks like the point (a blurred frame may look a little less like it)
                    off = (off / Float(Self.area)).squareRoot()
                    guard off < 0.62 * p.spread + 2.5 else { return }
                    let c = at + e
                    p.nx = c.x
                    p.ny = c.y
                    p.seen = true
                }
            }
        }
        var out: [Pair] = []
        out.reserveCapacity(n)
        for i in 0..<n where points[i].seen {
            out.append(Pair(a: unit(points[i].x, points[i].y), b: unit(points[i].nx, points[i].ny),
                            w: Double(points[i].weight), id: i))
        }
        return out
    }

    /// The window at `c`, its sides along hx and hy.
    @inline(__always) private static func turned(_ l: GrayPyramid.Level, _ c: SIMD2<Float>, _ hx: SIMD2<Float>, _ hy: SIMD2<Float>,
                                                 _ out: UnsafeMutablePointer<Float>) -> Bool {
        let half = Float(side / 2)
        let o = c - hx * half - hy * half
        for (u, v) in [(Float(0), Float(0)), (Float(side - 1), 0), (0, Float(side - 1)), (Float(side - 1), Float(side - 1))] {
            let q = o + hx * u + hy * v
            guard q.x >= 0, q.y >= 0, q.x < Float(l.w - 1), q.y < Float(l.h - 1) else { return false }
        }
        for j in 0..<side {
            var q = o + hy * Float(j)
            for i in 0..<side {
                let x0 = Int(q.x), y0 = Int(q.y)
                let fx = q.x - Float(x0), fy = q.y - Float(y0)
                let r = l.px + y0 * l.w + x0
                let a = r[0] + (r[1] - r[0]) * fx, b = r[l.w] + (r[l.w + 1] - r[l.w]) * fx
                out[j * side + i] = a + (b - a) * fy
                q += hx
            }
        }
        return true
    }

    // MARK: One move for all of them

    struct Fit {
        var move: Mat3
        var count: Int      // points that agree
        var share: Double   // of those that were found (by their say)
        var off: Double     // how far off those are on average, picture heights
    }

    /// The move with perspective that fits the pairs best, from a guess near it. Pairs that are far off count less and
    /// less (things moving in the shot). `points` learn how well they went along.
    private func fitMove(_ p: [Pair], _ guess: Mat3) -> Fit? {
        guard p.count >= 8 else { return nil }
        var m = guess
        var gone = StabVec()
        let px = 1 / Double(h)
        // skew and perspective need a good spread of points: held near the guess by as much as a few points would
        let hold = 0.3
        var scale = 3 * px
        var off = [Double](repeating: 0, count: p.count)
        for turn in 0..<9 {
            var A = [Double](repeating: 0, count: 64), b = [Double](repeating: 0, count: 8)
            for (k, q) in p.enumerated() {
                let o = m.apply(q.a.x, q.a.y)
                let rx = q.b.x - o.x, ry = q.b.y - o.y
                let e = rx * rx + ry * ry
                off[k] = e.squareRoot()
                let u = e / (scale * scale)
                if u > 9 { continue }
                let wt = q.w * q.w / ((1 + u) * (1 + u))
                var fx = StabVec(), fy = StabVec()
                for j in 0..<8 { let f = basis.field(j, o.x, o.y); fx[j] = f.x; fy[j] = f.y }
                for i in 0..<8 {
                    b[i] += wt * (fx[i] * rx + fy[i] * ry)
                    for j in i..<8 { A[i * 8 + j] += wt * (fx[i] * fx[j] + fy[i] * fy[j]) }
                }
            }
            for i in 0..<8 {
                if i >= 4 { A[i * 9] += hold; b[i] -= hold * gone[i] }
                A[i * 9] += 1e-3
            }
            guard let x = Self.solve8(&A, &b) else { return nil }
            let step = StabVec(x)
            m = basis.move(step).times(m).normalized
            gone = gone.plus(step)
            if turn >= 1 {
                // how far the agreeing half is off, and from then on that decides who agrees
                let half = off.sorted()[p.count / 3]
                scale = min(max(half * 2.2, 0.45 * px), scale)
            }
            if turn > 3 && step.size < 2e-6 { break }
        }
        var count = 0, say = 0.0, all = 0.0, sum = 0.0
        let near = max(scale * 2, 0.9 * px)
        for (k, q) in p.enumerated() {
            let o = m.apply(q.a.x, q.a.y)
            off[k] = hypot(q.b.x - o.x, q.b.y - o.y)
            all += q.w
            let yes = off[k] < near
            if yes { count += 1; say += q.w; sum += off[k] }
            points[q.id].good = yes
            points[q.id].weight += ((yes ? 1 : 0.05) - points[q.id].weight) * 0.08
        }
        guard count >= 6 else { return nil }
        return Fit(move: m, count: count, share: say / max(all, 1e-9), off: sum / Double(count))
    }

    /// Eight equations (upper half given), by Cholesky.
    static func solve8(_ A: inout [Double], _ b: inout [Double]) -> [Double]? {
        for i in 0..<8 {
            for j in i..<8 {
                var s = A[i * 8 + j]
                for k in 0..<i { s -= A[k * 8 + i] * A[k * 8 + j] }
                if i == j {
                    guard s > 1e-14 else { return nil }
                    A[i * 9] = s.squareRoot()
                } else {
                    A[i * 8 + j] = s / A[i * 9]
                }
            }
        }
        for i in 0..<8 {
            var s = b[i]
            for k in 0..<i { s -= A[k * 8 + i] * b[k] }
            b[i] = s / A[i * 9]
        }
        for i in stride(from: 7, through: 0, by: -1) {
            var s = b[i]
            for k in (i + 1)..<max(8, i + 1) { s -= A[i * 8 + k] * b[k] }
            b[i] = s / A[i * 9]
        }
        return b
    }

    // MARK: Another shot

    /// The two frames have little in common, even with the picture moved.
    private func looksLikeCut(_ a: GrayPyramid, _ b: GrayPyramid) -> Bool {
        guard let A = a.levels.last, let B = b.levels.last else { return false }
        // brightness spread over a coarse grid, compared as histograms: a pan keeps them, a cut doesn't
        func bins(_ l: GrayPyramid.Level) -> [Float] {
            var h = [Float](repeating: 0, count: 32)
            for i in 0..<(l.w * l.h) { h[min(max(Int(l.px[i] / 8), 0), 31)] += 1 }
            return h.map { $0 / Float(l.w * l.h) }
        }
        let p = bins(A), q = bins(B)
        var d: Float = 0
        for i in 0..<32 { d += abs(p[i] - q[i]) }
        // and no way of laying one over the other makes them alike (a jolt or a quick pan does)
        return d > 0.5 && (shifted(a, b)?.alike ?? 0) < 0.6
    }

    /// Runs `work` for 0..<n on all cores, in chunks.
    private static func spread(_ n: Int, _ work: (Int) -> Void) {
        let chunk = 24
        let parts = (n + chunk - 1) / chunk
        DispatchQueue.concurrentPerform(iterations: parts) { p in
            for i in (p * chunk)..<min(n, (p + 1) * chunk) { work(i) }
        }
    }
}

/// Lets the workers of one loop write each to its own place.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ v: T) { value = v }
}

/// Turns the steps of a tracker into a saved motion: gaps filled in, and how the camera reads its picture out.
final class SteadyMeasure {
    private let tracker: SteadyTracker
    private var t: [Double] = []
    private var moves: [StabVec] = []
    private var sure: [Double] = []
    private var cuts: [Int] = []
    private let basis: StabBasis
    let aspect: Double

    init(w: Int, h: Int) {
        tracker = SteadyTracker(w: w, h: h)
        aspect = Double(w) / Double(h)
        basis = StabBasis(aspect: aspect)
    }

    func add(_ time: Double, cut: Bool = false, fill: (UnsafeMutablePointer<Float>) -> Void) {
        let s = tracker.next(cut: cut && !t.isEmpty, fill: fill)
        if s.cut && !t.isEmpty { cuts.append(t.count) }
        t.append(time)
        moves.append(basis.strengths(ofMove: s.move))
        sure.append(s.sure)
    }

    var keys: Int { tracker.keys }

    /// `lines`: whether the frames come straight from a camera (a composed picture has no single readout).
    func finish(lines: Bool = true) -> StabMotion {
        var m = moves
        Self.fill(&m, sure, cuts)
        let r = lines ? Self.readout(m, sure: sure, t: t, cuts: cuts, basis: basis) : (x: 0, y: 0)
        return StabMotion(aspect: aspect, t: t, moves: m, sure: sure, cuts: cuts, readout: [r.x, r.y])
    }

    /// Frames nothing could be measured on: between their neighbours.
    static func fill(_ m: inout [StabVec], _ sure: [Double], _ cuts: [Int]) {
        var i = 1
        while i < m.count {
            guard sure[i] <= 0, !cuts.contains(i) else { i += 1; continue }
            var j = i
            while j < m.count, sure[j] <= 0, !cuts.contains(j) { j += 1 }
            let a = i > 1 && !cuts.contains(i - 1) ? m[i - 1] : nil, b = j < m.count && !cuts.contains(j) ? m[j] : nil
            for k in i..<j {
                let f = Double(k - i + 1) / Double(j - i + 1)
                switch (a, b) {
                case (let a?, let b?): m[k] = a.times(1 - f).plus(b.times(f))
                case (let a?, nil): m[k] = a.times(1 - f)
                case (nil, let b?): m[k] = b.times(f)
                default: m[k] = StabVec()
                }
            }
            i = j
        }
    }

    /// How long the camera takes to read its picture out, from how the picture leans when it speeds up: a line read
    /// later has moved further, so the skew follows the change of speed. Fitted over the whole clip, sudden outliers
    /// counting less. 0, 0 when the clip doesn't tell (hardly any shake, or it doesn't fit).
    static func readout(_ m: [StabVec], sure: [Double], t: [Double], cuts: [Int], basis: StabBasis) -> (x: Double, y: Double) {
        let n = m.count
        guard n > 20 else { return (0, 0) }
        // skew (s1, s2 raw) = (vx rx - vy ry, vx ry + vy rx) / 2, by the change of speed
        var rows: [(ax: Double, ay: Double, s: Double)] = []
        let marks = [0] + cuts + [n]
        let shots = zip(marks, marks.dropFirst()).compactMap { $0 < $1 ? $0..<$1 : nil }
        let speed = StabMotion.speeds(m, t: t, shots: shots).speed
        for shot in shots where shot.count > 14 {
            // both sides without what is quicker than a hand can shake: up there is only noise, and noise in the change
            // of speed would make the answer too small
            let dt = (t[shot.upperBound - 1] - t[shot.lowerBound]) / Double(shot.count - 1)
            let width = 0.02
            let reach = max(1, Int(2.5 * width / dt)), soft = (-reach...reach).map { exp(-pow(Double($0) * dt / width, 2) / 2) }
            func calm(_ i: Int, _ v: (Int) -> Double) -> Double? {
                var sum = 0.0, w = 0.0
                for k in -reach...reach {
                    let q = i + k
                    guard q > shot.lowerBound + 3, q < shot.upperBound - 3, sure[q] > 0.3 else { if k == 0 { return nil }; continue }
                    sum += soft[k + reach] * v(q)
                    w += soft[k + reach]
                }
                return sum / w
            }
            for i in (shot.lowerBound + 4)..<(shot.upperBound - 3) {
                guard let vx = calm(i, { speed[$0][0] - speed[$0 - 1][0] }), let vy = calm(i, { speed[$0][1] - speed[$0 - 1][1] }),
                      let s1 = calm(i, { m[$0][4] / basis.nSkew }), let s2 = calm(i, { m[$0][5] / basis.nSkew }) else { continue }
                rows.append((vx / 2, -vy / 2, s1))
                rows.append((vy / 2, vx / 2, s2))
            }
        }
        guard rows.count > 40 else { return (0, 0) }
        var rx = 0.0, ry = 0.0
        var scale = Double.infinity
        for _ in 0..<12 {
            var xx = 0.0, xy = 0.0, yy = 0.0, bx = 0.0, by = 0.0
            for r in rows {
                let e = r.s - r.ax * rx - r.ay * ry
                let w = scale.isFinite ? 1 / (1 + e * e / (scale * scale)) : 1
                xx += w * r.ax * r.ax; xy += w * r.ax * r.ay; yy += w * r.ay * r.ay
                bx += w * r.ax * r.s; by += w * r.ay * r.s
            }
            let det = xx * yy - xy * xy
            guard det > 1e-18 else { return (0, 0) }
            rx = (yy * bx - xy * by) / det
            ry = (xx * by - xy * bx) / det
            let off = rows.map { abs($0.s - $0.ax * rx - $0.ay * ry) }.sorted()
            scale = max(off[off.count / 2] * 2, 1e-7)
        }
        // it has to stand well clear of the noise
        var xx = 0.0, yy = 0.0, off = 0.0, all = 0.0
        for r in rows {
            let e = r.s - r.ax * rx - r.ay * ry
            let w = 1 / (1 + e * e / (scale * scale))
            xx += w * r.ax * r.ax
            yy += w * r.ay * r.ay
            off += w * e * e
            all += w
        }
        let noise = (off / max(all, 1)).squareRoot()
        let sureX = abs(rx) * xx.squareRoot() / max(noise, 1e-12), sureY = abs(ry) * yy.squareRoot() / max(noise, 1e-12)
        guard max(sureX, sureY) > 6 else { return (0, 0) }
        // one way only: lines are read along one side of the picture
        if abs(ry) >= abs(rx) { rx = 0 } else { ry = 0 }
        guard max(abs(rx), abs(ry)) < 0.06 else { return (0, 0) }
        return (rx, ry)
    }
}
