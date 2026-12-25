import CoreGraphics
import CoreImage
import Foundation
import simd

/// Follows an area by lasting points: every point keeps its place on the object (`home`, in the area's own
/// coordinates), and each frame one shift + turn + zoom is fitted from those places to where the points are now.
/// So the area does not creep the way a chain of frame to frame moves does, and every point has a real path.
final class PointFollower {
    struct Point {
        let id: Int
        var home: SIMD2<Double>
        var at: SIMD2<Float>
        var age = 0
        var strikes = 0
        /// Counted in this frame's fit.
        var used = true
    }
    private(set) var points: [Point] = []
    /// Points let go in the last frame (where they were last seen): they slid off, or were covered.
    private(set) var dropped: [Point] = []
    private(set) var cx: Double, cy: Double
    private(set) var a = 0.0, z = 0.0
    let hw: Double, hh: Double
    let W: Double, H: Double
    /// Frames in a row without enough points that agree.
    private(set) var lostFrames = 0
    /// 0...1: how many of the points agreed in the last frame.
    private(set) var agreement = 1.0
    /// Says whether a spot (pixels) belongs to the object; nil: everything in the area does.
    var belongs: ((SIMD2<Float>) -> Bool)?
    /// No new points while the area may be covered: they would land on whatever covers it.
    var adds = true
    /// The mask of what belongs is from this very frame.
    var fresh = true
    /// No points at all for now.
    var hold = false
    private var prev: [GrayImage]?
    private var nextID = 0
    private var frames = 0
    private(set) var wanted = 0

    init(box: CGRect, size: CGSize) {
        W = Double(size.width); H = Double(size.height)
        cx = Double(box.midX) * W; cy = Double(box.midY) * H
        hw = min(max(Double(box.width) * W / 2, 12), W / 2)
        hh = min(max(Double(box.height) * H / 2, 12), H / 2)
    }

    /// The area's look: a small grey patch sampled where the pose puts it (so turn and zoom don't change it),
    /// brightness and contrast evened out; nil when there is nothing to see.
    func look(_ g: GrayImage, at c0: SIMD2<Double>, a: Double, z z0: Double, n: Int = 20) -> [Float]? {
        // `g` may be a smaller copy of the frame
        let f = Double(g.w) / W, c = c0 * f, z = z0 + log(f)
        let k = exp(z), co = cos(a) * k, si = sin(a) * k
        var v = [Float](repeating: 0, count: n * n), mean: Float = 0
        let cell = 2 / Double(n)
        for j in 0..<n {
            let hy = ((Double(j) + 0.5) * cell - 1) * hh * 0.9
            for i in 0..<n {
                let hx = ((Double(i) + 0.5) * cell - 1) * hw * 0.9
                let px = c.x + co * hx - si * hy
                let py = c.y + si * hx + co * hy
                let s = g.sample(Float(px), Float(py))
                v[j * n + i] = s
                mean += s
            }
        }
        mean /= Float(n * n)
        var len: Float = 0
        for q in v.indices { v[q] -= mean; len += v[q] * v[q] }
        len = len.squareRoot()
        guard len > Float(n) else { return nil }
        for q in v.indices { v[q] /= len }
        return v
    }
    /// The frame just followed (contrast-boosted, grey).
    var seenFrame: GrayImage? { prev?.first }
    /// Half its size: less noise, enough for looks.
    var seenHalf: GrayImage? { prev.map { $0.count > 1 ? $0[1] : $0[0] } }

    private func out(_ h: SIMD2<Double>) -> SIMD2<Double> {
        let k = exp(z), c = cos(a) * k, s = sin(a) * k
        return SIMD2(cx + c * h.x - s * h.y, cy + s * h.x + c * h.y)
    }
    private func home(_ p: SIMD2<Float>) -> SIMD2<Double> {
        let k = exp(-z), c = cos(-a) * k, s = sin(-a) * k
        let d = SIMD2(Double(p.x) - cx, Double(p.y) - cy)
        return SIMD2(c * d.x - s * d.y, s * d.x + c * d.y)
    }
    var corners: [SIMD2<Double>] {
        [SIMD2(-hw, -hh), SIMD2(hw, -hh), SIMD2(hw, hh), SIMD2(-hw, hh)].map(out)
    }

    /// Moves the whole area (Vision found it elsewhere): the points are picked again there.
    func move(to c: SIMD2<Double>, zoom: Double? = nil, turn: Double? = nil) {
        if let turn { a = turn }
        cx = c.x; cy = c.y
        dropped += points
        if let zoom { z = zoom }
        points = []
    }

    var wantsMore: Bool { points.filter(\.used).count < max(8, wanted * 8 / 10) || frames % 8 == 0 }

    /// Lets every point go and picks new ones where the area is now.
    func repick() {
        dropped += points
        points = []
        if let g = prev?.first { add(g, fresh: false) }
    }

    private func add(_ g: GrayImage, fresh: Bool) {
        let q = corners
        let x0 = q.map(\.x).min()!, x1 = q.map(\.x).max()!, y0 = q.map(\.y).min()!, y1 = q.map(\.y).max()!
        let r = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        var found = g.corners(in: r, cells: 9, threshold: 25)
        if found.count < 14 { found = g.corners(in: r, cells: 9, threshold: 4) }
        let gap = max(5, Float(min(r.width, r.height)) / 13)
        for p in found {
            let h = home(p)
            guard abs(h.x) < hw * 0.97, abs(h.y) < hh * 0.97, belongs?(p) ?? true else { continue }
            if points.contains(where: { simd_distance($0.at, p) < gap }) { continue }
            points.append(Point(id: nextID, home: h, at: p))
            nextID += 1
        }
        if fresh { wanted = points.count }
    }

    /// How grainy the last frame was.
    private(set) var noise: Float = 0
    var grainy: Bool { noise > 5 }
    /// A dark shot is brightened first (by the same amount all along): the contrast boost would crush it to black.
    private var gain: CGFloat?
    private func lit(_ cg: CGImage) -> CGImage {
        if gain == nil, let g = GrayImage(cg) {
            let s = stride(from: 0, to: g.px.count, by: 13).map { g.px[$0] }.sorted()
            gain = s.isEmpty ? 1 : min(6, max(1, 190 / CGFloat(max(s[s.count * 97 / 100], 1))))
        }
        guard let k = gain, k > 1.3 else { return cg }
        let i = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
        let o = i.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0),
        ])
        return Self.raw.createCGImage(o, from: i.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) ?? cg
    }
    nonisolated(unsafe) private static let raw = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    /// How grainy a frame is (the median of how much a pixel sticks out of its neighbours).
    static func noise(_ g: GrayImage) -> Float {
        var v: [Float] = []
        for y in stride(from: 4, to: g.h - 4, by: 7) {
            for x in stride(from: 4, to: g.w - 4, by: 7) {
                let beside: Float = g.at(x - 1, y) + g.at(x + 1, y)
                let above: Float = g.at(x, y - 1) + g.at(x, y + 1)
                v.append(abs(g.at(x, y) * 4 - beside - above))
            }
        }
        v.sort()
        return v.isEmpty ? 0 : v[v.count / 2] / 3
    }
    static func soft(_ g: GrayImage) -> GrayImage {
        var h = g.px, o = g.px
        let w = g.w
        for y in 0..<g.h {
            for i in (y * w + 1)..<(y * w + w - 1) {
                let ends: Float = g.px[i - 1] + g.px[i + 1]
                h[i] = (ends + 2 * g.px[i]) / 4
            }
        }
        for i in w..<(w * (g.h - 1)) {
            let ends: Float = h[i - w] + h[i + w]
            o[i] = (ends + 2 * h[i]) / 4
        }
        return GrayImage(w: g.w, h: g.h, px: o)
    }

    func step(_ cg: CGImage) {
        guard var g = GrayImage(Analyzer.trackingFrame(lit(cg))) else { return }
        // grain (a dark shot): evened out before anything is measured
        noise = Self.noise(g)
        if grainy { g = Self.soft(g); if noise > 9 { g = Self.soft(g) } }
        let next = g.pyramid(levels: 3)
        defer { prev = next; frames += 1 }
        dropped = []
        guard let pa = prev, pa[0].w == g.w, pa[0].h == g.h else { add(g, fresh: true); return }
        let back = max(0.8, Float(g.w) / 700) * (grainy ? 1.8 : 1)
        var live: [Point] = []
        for var p in points {
            guard let f = LucasKanade.follow(p.at, from: pa, to: next) else { dropped.append(p); continue }
            let q = p.at + f.move
            guard q.x > 2, q.y > 2, q.x < Float(g.w - 3), q.y < Float(g.h - 3), f.residual < 30,
                  let e = LucasKanade.track(q, from: next, to: pa), simd_length(q + e - p.at) < back else { dropped.append(p); continue }
            p.at = q
            live.append(p)
        }
        let tol = max(1.6, hypot(hw, hh) * exp(z) * 0.035)
        let fit = Self.fit(live.map(\.home), live.map { SIMD2(Double($0.at.x), Double($0.at.y)) },
                           weights: live.map { 1 + Double(min($0.age, 20)) / 5 }, tolerance: tol, near: (a, z))
        if let (m, ins) = fit, ins.count >= max(5, live.count * 2 / 5) {
            cx = m.x; cy = m.y
            a += remainder(m.a - a, 2 * .pi)
            z = m.z
            let on = Set(ins)
            agreement = Double(ins.count) / Double(max(live.count + dropped.count, 1))
            var kept: [Point] = []
            for (k, var p) in live.enumerated() {
                p.used = on.contains(k)
                p.age += 1
                p.strikes = p.used ? max(0, p.strikes - 1) : p.strikes + 1
                if p.strikes > 5 { p.used = false; dropped.append(p) } else { kept.append(p) }
            }
            points = kept
            lostFrames = 0
            if adds, fresh, agreement > 0.7, points.filter(\.used).count < max(8, wanted * 7 / 10) || frames % 8 == 0 { add(g, fresh: false) }
        } else {
            lostFrames += 1
            agreement = 0
            if live.count >= 2 {
                let d = live.map { p in SIMD2(Double(p.at.x), Double(p.at.y)) - out(p.home) }
                cx += d.map(\.x).sorted()[d.count / 2]; cy += d.map(\.y).sorted()[d.count / 2]
            }
            points = []
            if !hold { add(g, fresh: false) }
        }
        cx = min(max(cx, 0), W); cy = min(max(cy, 0), H)
    }

    /// Shift + turn + zoom most points agree on (RANSAC, then weighted least squares twice).
    static func fit(_ s: [SIMD2<Double>], _ d: [SIMD2<Double>], weights: [Double], tolerance: Double, near: (a: Double, z: Double))
        -> ((x: Double, y: Double, a: Double, z: Double), [Int])? {
        let n = s.count
        guard n >= 5 else { return nil }
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        typealias M = (x: Double, y: Double, c: Double, s: Double)
        func solve(_ idx: [Int]) -> M? {
            var w = 0.0, ms = SIMD2<Double>(0, 0), md = SIMD2<Double>(0, 0)
            for i in idx { w += weights[i]; ms += s[i] * weights[i]; md += d[i] * weights[i] }
            ms /= w; md /= w
            var xx = 0.0, ab = 0.0, ba = 0.0
            for i in idx {
                let p = s[i] - ms, q = d[i] - md
                xx += weights[i] * (p.x * p.x + p.y * p.y)
                ab += weights[i] * (p.x * q.x + p.y * q.y)
                ba += weights[i] * (p.x * q.y - p.y * q.x)
            }
            guard xx > 1e-6 else { return nil }
            let c = ab / xx, v = ba / xx
            return (md.x - (c * ms.x - v * ms.y), md.y - (v * ms.x + c * ms.y), c, v)
        }
        func agree(_ m: M) -> [Int] {
            (0..<n).filter { i in
                let ex: Double = m.c * s[i].x - m.s * s[i].y + m.x - d[i].x
                let ey: Double = m.s * s[i].x + m.c * s[i].y + m.y - d[i].y
                return ex * ex + ey * ey < tolerance * tolerance
            }
        }
        func weight(_ i: [Int]) -> Double { i.reduce(0) { $0 + weights[$1] } }
        var best: [Int] = [], bw = 0.0
        for _ in 0..<140 {
            let i = rnd(), j = rnd()
            guard i != j, let m = solve([i, j]) else { continue }
            let k = log(hypot(m.c, m.s)) - near.z, t = remainder(atan2(m.s, m.c) - near.a, 2 * .pi)
            guard abs(k) < 0.15, abs(t) < 0.3 else { continue }
            let ins = agree(m), w = weight(ins)
            if w > bw { best = ins; bw = w }
        }
        guard best.count >= 5, var m = solve(best) else { return nil }
        for _ in 0..<2 {
            let again = agree(m)
            guard again.count >= 5, let m2 = solve(again) else { break }
            m = m2; best = again
        }
        return ((m.x, m.y, atan2(m.s, m.c), log(max(hypot(m.c, m.s), 1e-6))), best)
    }
}
