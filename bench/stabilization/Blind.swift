import AVFoundation
import Foundation

/// The finished picture measured from scratch: nothing the stabilizer measured is used. Small places all over the
/// corrected picture are followed frame to frame, each on its own, so a wobble inside the picture shows too.
final class Blind {
    static let cols = 5, rows = 3
    let result: Result
    let w: Int, h: Int
    var last: GrayPyramid?, spare: GrayPyramid?
    var path = [[SIMD2<Double>]](repeating: [.zero], count: cols * rows)

    init(_ r: Result, w: Int, h: Int) { result = r; self.w = w; self.h = h }

    func add(_ i: Int, _ src: UnsafePointer<Float>) {
        let cur = spare ?? GrayPyramid(w: w, h: h)
        spare = nil
        let out = cur.levels[0].px
        let W = w, H = h
        DispatchQueue.concurrentPerform(iterations: H) { row in
            let y = (Double(H) / 2 - Double(row) - 0.5) / Double(H)
            for col in 0..<W {
                let p = result.source(i, ((Double(col) + 0.5 - Double(W) / 2) / Double(H), y))
                let fx = min(max(p.x * Double(H) + Double(W) / 2 - 0.5, 0), Double(W) - 1.001), fy = min(max(Double(H) / 2 - p.y * Double(H) - 0.5, 0), Double(H) - 1.001)
                let x0 = Int(fx), y0 = Int(fy)
                let u = Float(fx - Double(x0)), v = Float(fy - Double(y0))
                let r = src + y0 * W + x0
                let a = r[0] + (r[1] - r[0]) * u, b = r[W] + (r[W + 1] - r[W]) * u
                out[row * W + col] = a + (b - a) * v
            }
        }
        cur.shrink()
        defer { spare = last; last = cur }
        guard let prev = last else { return }
        let n = Self.cols * Self.rows
        var step = [SIMD2<Double>?](repeating: nil, count: n)
        step.withUnsafeMutableBufferPointer { s in
            let o = UncheckedBox(s)
            DispatchQueue.concurrentPerform(iterations: n) { k in o.value[k] = cell(k, prev, cur) }
        }
        // a place with nothing to hold on to goes along with the others
        let seen = step.compactMap { $0 }
        let mid = SIMD2(Self.median(seen.map(\.x)), Self.median(seen.map(\.y)))
        for k in 0..<n { path[k].append(path[k].last! + (step[k] ?? mid)) }
    }

    static func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }

    private func cell(_ k: Int, _ a: GrayPyramid, _ b: GrayPyramid) -> SIMD2<Double>? {
        let cw = w / Self.cols, ch = h / Self.rows, x0 = (k % Self.cols) * cw, y0 = (k / Self.cols) * ch
        let l = a.levels[0]
        var found: [(Float, Int, Int)] = []
        // the strongest corner of each of 6 x 6 parts
        for gy in 0..<6 { for gx in 0..<6 {
            var best: (Float, Int, Int) = (0, 0, 0)
            let bx = x0 + gx * cw / 6, by = y0 + gy * ch / 6
            for y in stride(from: max(by, 14), to: min(by + ch / 6, h - 14), by: 3) { for x in stride(from: max(bx, 14), to: min(bx + cw / 6, w - 14), by: 3) {
                var xx: Float = 0, yy: Float = 0, xy: Float = 0
                for dy in stride(from: -4, through: 4, by: 2) { for dx in stride(from: -4, through: 4, by: 2) {
                    let p = l.px + (y + dy) * w + x + dx
                    let ix = p[1] - p[-1], iy = p[w] - p[-w]
                    xx += ix * ix; yy += iy * iy; xy += ix * iy
                } }
                let t = (xx + yy) / 2, q = (((xx - yy) / 2) * ((xx - yy) / 2) + xy * xy).squareRoot()
                if t - q > best.0 { best = (t - q, x, y) }
            } }
            if best.0 > 60 { found.append(best) }
        } }
        var dx: [Double] = [], dy: [Double] = []
        for f in found {
            let p = SIMD2(Float(f.1), Float(f.2))
            if let d = SteadyTracker.follow(p, a, b, start: .zero) { dx.append(Double(d.x)); dy.append(Double(d.y)) }
        }
        guard dx.count >= 5 else { return nil }
        return SIMD2(Self.median(dx), Self.median(dy)) / Double(h)
    }

    /// Shake and sudden changes like `Scorer`, and how differently the places move (wobble inside the picture).
    /// `quiver`: the sudden part of that wobble alone (what looks like jelly; things at different distances pass each
    /// other slowly and don't count here).
    func score(_ dt: Double) -> (shake: Double, jerk: Double, wobble: Double, quiver: Double) {
        let n = path[0].count
        // the middle one of the places: people walking through some of them don't count
        var hi: [Double] = [], je: [Double] = [], wo: [Double] = []
        var quick = [[SIMD2<Double>]](repeating: [], count: path.count)
        for (k, p) in path.enumerated() {
            let sx = Scorer.smooth(p.map(\.x), dt), sy = Scorer.smooth(p.map(\.y), dt)
            quick[k] = (0..<n).map { p[$0] - SIMD2(sx[$0], sy[$0]) }
            hi.append(quick[k].reduce(0) { $0 + $1.x * $1.x + $1.y * $1.y } / Double(n))
            je.append((2..<n).reduce(0) { let q = p[$1] - p[$1 - 1] * 2 + p[$1 - 2]; return $0 + q.x * q.x + q.y * q.y } / Double(n))
        }
        let mid = (0..<n).map { i in SIMD2(Self.median(quick.map { $0[i].x }), Self.median(quick.map { $0[i].y })) }
        for q in quick { wo.append((0..<n).reduce(0) { let d = q[$1] - mid[$1]; return $0 + d.x * d.x + d.y * d.y } / Double(n)) }
        let jump = path.map { p in (0..<n).map { $0 < 2 ? .zero : p[$0] - p[$0 - 1] * 2 + p[$0 - 2] } }
        let jumps = (0..<n).map { i in SIMD2(Self.median(jump.map { $0[i].x }), Self.median(jump.map { $0[i].y })) }
        let qu = jump.map { q in (0..<n).reduce(0.0) { let d = q[$1] - jumps[$1]; return $0 + d.x * d.x + d.y * d.y } / Double(n) }
        return (Self.median(hi).squareRoot() * 1080, Self.median(je).squareRoot() * 1080, Self.median(wo).squareRoot() * 1080, Self.median(qu).squareRoot() * 1080)
    }
}

/// Draws each result and measures it from scratch.
func blind(_ c: Clip, _ list: [Result]) {
    let x = open(c, deep: false)
    x.0.startReading()
    var plane = SteadyReader.Plane()
    let k = 960 / max(c.size.width, c.size.height), w = Int(c.size.width * k), h = Int(c.size.height * k)
    let turned = x.4 == .left || x.4 == .right
    let all = list.map { Blind($0, w: w, h: h) }
    let buf = UnsafeMutablePointer<Float>.allocate(capacity: w * h)
    var i = 0
    while let sb = x.1.copyNextSampleBuffer() {
        guard let pb = CMSampleBufferGetImageBuffer(sb), i < c.t.count else { continue }
        _ = plane.load(pb, w: turned ? h : w, h: turned ? w : h)
        plane.write(to: buf, x.4)
        for b in all { b.add(i, buf) }
        i += 1
    }
    buf.deallocate()
    let dt = (c.t[c.t.count - 1] - c.t[0]) / Double(c.t.count - 1)
    print(c.url.deletingPathExtension().lastPathComponent + "  zmereno znovu z hotoveho obrazu (px z 1080)")
    for b in all {
        let s = b.score(dt)
        print("   " + b.result.name.padding(toLength: 26, withPad: " ", startingAt: 0) + String(format: " otres %6.2f  trhnuti %6.2f  vlneni uvnitr %6.2f  rychle %6.2f  zoom %4.1f %%", s.shake, s.jerk, s.wobble, s.quiver, ((b.result.zoom.max() ?? 1) - 1) * 100))
    }
}
