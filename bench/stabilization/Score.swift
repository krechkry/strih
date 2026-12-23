import Foundation

// How much shake is left, in numbers.

/// What a stabilizer did with a clip: where each point of the footage goes on frame i (corrected picture, zoom
/// included), and back.
struct Result {
    var name: String
    var target: (Int, (x: Double, y: Double)) -> (x: Double, y: Double)
    var source: (Int, (x: Double, y: Double)) -> (x: Double, y: Double)
    var zoom: [Double]
}

struct Score {
    var shake: Double     // points of the corrected picture trembling around their own calm path, px of 1080 (rms)
    var jerk: Double      // sudden changes of speed, px of 1080 a frame (rms)
    var drift: Double     // slow movement left, px of 1080 (rms) around the clip's middle
    var zoom: Double      // % on average
    var zoomMost: Double
    var bend: Double      // how much the correction skews and tilts the picture, px of 1080 at the corners (95 %)
}

enum Scorer {
    static let grid: [(x: Double, y: Double)] = {
        var g: [(Double, Double)] = []
        for y in [-0.36, 0.0, 0.36] { for x in [-0.64, -0.32, 0.0, 0.32, 0.64] { g.append((x, y)) } }
        return g
    }()

    /// `follow(i, p)`: where the point p of frame i - 1's footage is in frame i's (the truth, or measured).
    static func score(_ r: Result, frames n: Int, dt: Double, aspect: Double, from: Int = 1,
                      follow: (Int, (x: Double, y: Double)) -> (x: Double, y: Double)) -> Score {
        let pts = grid.map { (x: $0.x * aspect / (16.0 / 9), y: $0.y) }
        var hi = 0.0, je = 0.0, lo = 0.0, count = 0.0, countJ = 0.0
        for q in pts {
            // what is at this place of the corrected picture, frame by frame: how far it moves, summed into a path
            var px = [Double](repeating: 0, count: n), py = px
            for i in max(1, from)..<n {
                let a = r.source(i - 1, q)
                let b = follow(i, a)
                let c = r.target(i, b)
                px[i] = px[i - 1] + c.x - q.x
                py[i] = py[i - 1] + c.y - q.y
            }
            let sx = smooth(px, dt), sy = smooth(py, dt)
            let mx = px.reduce(0, +) / Double(n), my = py.reduce(0, +) / Double(n)
            for i in 0..<n {
                hi += pow(px[i] - sx[i], 2) + pow(py[i] - sy[i], 2)
                lo += pow(sx[i] - mx, 2) + pow(sy[i] - my, 2)
                count += 1
                if i > 1 && i < n {
                    je += pow(px[i] - 2 * px[i - 1] + px[i - 2], 2) + pow(py[i] - 2 * py[i - 1] + py[i - 2], 2)
                    countJ += 1
                }
            }
        }
        // the correction's own skew: what is left of it after the best shift, turn and zoom
        let basis = StabBasis(aspect: aspect)
        var bends: [Double] = []
        for i in 0..<n {
            var worst = 0.0
            let cs = [(-aspect / 2, -0.5), (aspect / 2, -0.5), (aspect / 2, 0.5), (-aspect / 2, 0.5)].map { (x: $0.0 * 0.9, y: $0.1 * 0.9) }
            let to = cs.map { r.target(i, $0) }
            let f = similar(cs, to)
            for (a, b) in zip(cs, to) {
                let x = f.a * a.x - f.b * a.y + f.tx, y = f.b * a.x + f.a * a.y + f.ty
                worst = max(worst, hypot(b.x - x, b.y - y))
            }
            bends.append(worst)
        }
        _ = basis
        bends.sort()
        let z = r.zoom.map { ($0 - 1) * 100 }
        return Score(shake: (hi / count).squareRoot() * 1080, jerk: (je / countJ).squareRoot() * 1080,
                     drift: (lo / count).squareRoot() * 1080, zoom: z.reduce(0, +) / Double(max(z.count, 1)),
                     zoomMost: z.max() ?? 0, bend: bends[min(bends.count - 1, bends.count * 95 / 100)] * 1080)
    }

    static func similar(_ a: [(x: Double, y: Double)], _ b: [(x: Double, y: Double)]) -> (a: Double, b: Double, tx: Double, ty: Double) {
        let n = Double(a.count)
        let mx = a.reduce(0) { $0 + $1.x } / n, my = a.reduce(0) { $0 + $1.y } / n
        let nx = b.reduce(0) { $0 + $1.x } / n, ny = b.reduce(0) { $0 + $1.y } / n
        var s = 0.0, p = 0.0, q = 0.0
        for (u, v) in zip(a, b) {
            let ux = u.x - mx, uy = u.y - my, vx = v.x - nx, vy = v.y - ny
            s += ux * ux + uy * uy; p += ux * vx + uy * vy; q += ux * vy - uy * vx
        }
        let A = p / s, B = q / s
        return (A, B, nx - A * mx + B * my, ny - B * mx - A * my)
    }

    /// The calm path: what is slower than about once in a second and a half.
    static func smooth(_ v: [Double], _ dt: Double) -> [Double] {
        guard v.count > 2, dt > 0, dt.isFinite else { return v }
        let sigma = 0.35 / dt, r = Int(sigma * 3)
        return v.indices.map { i in
            var s = 0.0, w = 0.0
            // a line fitted through the neighbours, so the ends don't count as shake
            var sx = 0.0, sxx = 0.0, sxy = 0.0
            for k in max(0, i - r)...min(v.count - 1, i + r) {
                let d = Double(k - i), g = exp(-d * d / (2 * sigma * sigma))
                w += g; s += g * v[k]; sx += g * d; sxx += g * d * d; sxy += g * d * v[k]
            }
            let det = w * sxx - sx * sx
            return det > 1e-12 ? (sxx * s - sx * sxy) / det : s / w
        }
    }
}

/// Today's (before 1.6) engine as a result.
func before(_ path: [PathSample], aspect: Double, n: Int, times: [Double], strength: Double = 0.6, maxZoom: Double = 0.15,
            locked: Bool = false) -> Result? {
    guard let c = Stabilization(strength: strength, path: path, mode: locked ? .locked : .smooth, maxZoom: maxZoom).curve(aspect: aspect) else { return nil }
    let m = times.prefix(n).map { t -> Mat3 in
        let p = c.pose(at: t)
        let k = exp(p.z)
        return Mat3(a: k * cos(p.a) * p.crop, b: -k * sin(p.a) * p.crop, c: p.x * aspect * p.crop,
                    d: k * sin(p.a) * p.crop, e: k * cos(p.a) * p.crop, f: p.y * p.crop)
    }
    let back = m.map(\.inverse)
    return Result(name: "dnesni", target: { m[$0].apply($1.x, $1.y) }, source: { back[$0].apply($1.x, $1.y) },
                  zoom: [Double](repeating: c.crop, count: n))
}

func after(_ c: SteadyCurve, name: String = "nova") -> Result {
    let w = c.t.map { c.warp(at: $0) }
    return Result(name: name, target: { w[$0].target($1.x, $1.y) }, source: { w[$0].source($1.x, $1.y) }, zoom: w.map(\.forward.size))
}

func untouched(_ n: Int) -> Result {
    Result(name: "original", target: { $1 }, source: { $1 }, zoom: [Double](repeating: 1, count: n))
}

func row(_ name: String, _ s: Score) -> String {
    let p = name.padding(toLength: 26, withPad: " ", startingAt: 0)
    return p + String(format: " otres %6.2f  trhnuti %6.2f  pohyb %7.1f  zoom %5.1f %% (nejvic %5.1f)  zkresleni %5.1f", s.shake, s.jerk, s.drift, s.zoom, s.zoomMost, s.bend)
}
