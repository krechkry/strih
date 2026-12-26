import Foundation
import SonyMotion

/// Asks the picture itself which way the axes point and how the clocks meet: movement of the picture between frames
/// against the turning and the sensor movement in the same moment, plain least squares.
enum Regress {
    /// Least squares through normal equations.
    static func solve(_ rows: [[Double]], _ y: [Double], _ weights: [Double]? = nil) -> [Double] {
        let n = rows[0].count
        var a = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for (k, r) in rows.enumerated() {
            let w = weights?[k] ?? 1
            for i in 0..<n { for j in 0..<n { a[i][j] += w * r[i] * r[j] }; a[i][n] += w * r[i] * y[k] }
        }
        for i in 0..<n {
            let p = (i..<n).max { abs(a[$0][i]) < abs(a[$1][i]) }!
            a.swapAt(i, p)
            guard abs(a[i][i]) > 1e-18 else { return [Double](repeating: 0, count: n) }
            for r in 0..<n where r != i { let k = a[r][i] / a[i][i]; for c in i...n { a[r][c] -= k * a[i][c] } }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }

    static func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }

    /// Median movement (pixels) and turning (radians, clockwise on screen) of the picture between two frames.
    static func whole(_ pair: [Match], center: SIMD2<Double>) -> (move: SIMD2<Double>, turn: Double, zoom: Double)? {
        guard pair.count >= 25 else { return nil }
        var keep = pair.map { (p: SIMD2(Double($0.from.x), Double($0.from.y)) - center, d: SIMD2(Double($0.to.x - $0.from.x), Double($0.to.y - $0.from.y))) }
        let mx = median(keep.map(\.d.x)), my = median(keep.map(\.d.y))
        let far = keep.map { let e = $0.d - SIMD2(mx, my); return (e * e).sum().squareRoot() }
        let limit = max(4, 3 * median(far))
        keep = zip(keep, far).filter { $0.1 <= limit }.map(\.0)
        var fit = [mx, my, 0, 0]
        for _ in 0..<4 {
            guard keep.count >= 15 else { return nil }
            var rows: [[Double]] = [], y: [Double] = [], w: [Double] = []
            let miss = keep.map { k -> Double in
                let e = SIMD2(k.d.x - fit[0] - fit[2] * k.p.x + fit[3] * k.p.y, k.d.y - fit[1] - fit[2] * k.p.y - fit[3] * k.p.x)
                return (e * e).sum().squareRoot()
            }
            let s = max(0.05, 1.5 * median(miss))
            for (k, m) in zip(keep, miss) {
                let u = 1 / (1 + (m / s) * (m / s))
                rows.append([1, 0, k.p.x, -k.p.y]); y.append(k.d.x); w.append(u * u)
                rows.append([0, 1, k.p.y, k.p.x]); y.append(k.d.y); w.append(u * u)
            }
            fit = solve(rows, y, w)
        }
        return (SIMD2(fit[0], fit[1]), fit[3], fit[2])
    }

    static func run(_ m: SonyMotion, _ pairs: [[Match]], focal: Double?) {
        let center = SIMD2(Double(m.width) - 1, Double(m.height) - 1) / 2
        let seen = pairs.map { whole($0, center: center) }
        // running sums of the turning, on the packet clock
        var times: [Double] = [], sums: [SIMD3<Double>] = [], sum = SIMD3<Double>()
        for f in m.frames { for (i, g) in f.gyro.enumerated() { times.append(f.time + f.gyroOffset + Double(i) / f.gyroRate); sum += SIMD3<Double>(g) / f.gyroRate; sums.append(sum) } }
        func turned(_ t: Double) -> SIMD3<Double> { sample(times, sums, t) }
        let shiftT = m.frames.flatMap { f in f.sensorShift.map { f.time + $0.time } }, shiftV = m.frames.flatMap { $0.sensorShift.map(\.value) }
        let rollT = m.frames.flatMap { f in f.sensorRoll.map { f.time + $0.time } }, rollV = m.frames.flatMap { $0.sensorRoll.map(\.value) }
        let useShift = m.frames.contains { !$0.sensorShift.isEmpty }
        var best = (cost: Double.infinity, tau: 0.0, fits: [[Double]](), left: [0.0, 0, 0], all: [0.0, 0, 0])
        for step in stride(from: -40.0, through: 60.0, by: 0.5) {
            let tau = step / 1000
            var rows: [[Double]] = [], ys: [[Double]] = [[], [], []]
            for n in 0..<min(seen.count, m.frames.count - 1) {
                guard let s = seen[n] else { continue }
                let a = m.frames[n], b = m.frames[n + 1]
                let g = turned(b.time + tau) - turned(a.time + tau)
                let d = sample(shiftT, shiftV, b.time + tau) - sample(shiftT, shiftV, a.time + tau)
                let r = sample(rollT, rollV, b.time + tau) - sample(rollT, rollV, a.time + tau)
                guard let f = focal ?? a.focal else { continue }
                let px = m.focalPixels(a, focal: f)
                rows.append([g.x, g.y, g.z] + (useShift ? [d.x / f, d.y / f, r.z] : []))
                ys[0].append(s.move.x / px.x); ys[1].append(s.move.y / px.y); ys[2].append(s.turn)
            }
            guard rows.count > 30 else { print("not enough points"); return }
            let fits = ys.map { solve(rows, $0) }
            let left = zip(fits, ys).map { fit, y in rms(zip(rows, y).map { r, v in v - zip(r, fit).map(*).reduce(0, +) }) }
            let cost = (left[0] * left[0] + left[1] * left[1]).squareRoot()
            if cost < best.cost { best = (cost, tau, fits, left, ys.map(rms)) }
        }
        print(m.file, "best tau", best.tau * 1000, "ms; rows: picture x, y, turn; columns gyro x y z, sensor x y, sensor roll")
        for (i, f) in best.fits.enumerated() {
            print("  ", ["x", "y", "r"][i], f.map { String(format: "%7.3f", $0) }.joined(separator: " "), String(format: "  moved %.5f left %.5f = %.0f %%", best.all[i], best.left[i], 100 * best.left[i] / best.all[i]))
        }
    }

    static func rms(_ v: [Double]) -> Double { v.isEmpty ? 0 : (v.map { $0 * $0 }.reduce(0, +) / Double(v.count)).squareRoot() }

    static func sample(_ t: [Double], _ v: [SIMD3<Double>], _ at: Double) -> SIMD3<Double> {
        guard let first = t.first, let last = t.last else { return SIMD3() }
        if at <= first { return v[0] }
        if at >= last { return v[v.count - 1] }
        var lo = 0, hi = t.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if t[mid] <= at { lo = mid } else { hi = mid } }
        let k = (at - t[lo]) / max(t[hi] - t[lo], 1e-9)
        return v[lo] + (v[hi] - v[lo]) * k
    }
}
