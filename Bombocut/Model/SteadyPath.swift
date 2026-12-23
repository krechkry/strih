import Foundation

// Where the stabilized camera goes (iOS 1.6 01).
//
// The picture: a stiff, stretched string pulled through a tunnel. The tunnel is where the camera may be at each
// moment so that the zoom still hides the edges. A stretched string takes the shortest way, so it stands still as
// long as the tunnel lets it, then goes straight. Its stiffness rounds the places where it turns. It never leaves the
// tunnel, so the correction never lets go in the middle of a shake: where the tunnel is too narrow the string leans
// on its wall and the rest of the time it is as calm as before.
//
// In numbers: the least of  loose · c²  +  tension · speed²  +  stiffness · bend²  summed over the frames, with the
// tunnel as hard limits (a convex quadratic problem, solved by an interior point method). `c` is the correction,
// speed and bend are those of the corrected camera.
//
// Why like this (docs/stabilizace.md): the well known way ("L1 optimal camera paths", US 8,531,535) weighs the
// first, second and third derivative of the path together, usually as absolute values in a linear program. This one
// has no third derivative, no absolute values and no linear program.

/// Limits of one frame: up to `rows` lines, g · c <= h.
struct SteadyLimits {
    let rows: Int
    let d: Int
    var g: [Double]    // frames x rows x d
    var h: [Double]    // frames x rows

    init(frames: Int, rows: Int, d: Int) {
        self.rows = rows
        self.d = d
        g = [Double](repeating: 0, count: frames * rows * d)
        h = [Double](repeating: 1, count: frames * rows)
    }
}

enum SteadyPath {
    /// How calm: `loose` holds the correction near nothing (0: only the tunnel does), `tension` and `stiffness` in
    /// seconds squared and to the fourth, for each way of moving.
    struct Weights {
        var loose: [Double]
        var tension: [Double]
        var stiffness: [Double]
    }

    /// The corrections c (frames x d, one after another) that make  speed(t) = c(t) - c(t-1) + moved(t)  the calmest.
    /// `moved`: frames x d, how the picture moved since the frame before (the first one is not used); `dt`: seconds
    /// between frames; `start`: where to begin (must be inside the limits; nothing = no correction).
    /// `looser`: frames that hold the correction nearer to nothing than the others, as many times.
    static func solve(moved: [Double], d: Int, dt: Double, weights w: Weights, limits: SteadyLimits, looser: [Double]? = nil,
                      isCancelled: () -> Bool = { false }) -> [Double] {
        let n = moved.count / d
        guard n > 1 else { return [Double](repeating: 0, count: n * d) }
        let N = n * d
        let m = limits.rows

        // the quadratic: Q (banded) and its slope
        let band = 3 * d            // numbers kept per column: the diagonal and 3d - 1 under it
        var base = [Double](repeating: 0, count: N * band)
        var slope = [Double](repeating: 0, count: N)
        let kt = 1 / (dt * dt), kb = kt * kt
        for j in 0..<d {
            let al = w.tension[j] * kt, be = w.stiffness[j] * kb, mu = max(w.loose[j], 1e-9)
            for t in 0..<n {
                let i = t * d + j
                base[i * band] += mu * (looser?[t] ?? 1)
                if t > 0 {
                    // speed(t) = c(t) - c(t-1) + moved(t)
                    let v = moved[i]
                    base[i * band] += al
                    base[(i - d) * band] += al
                    base[(i - d) * band + d] -= al
                    slope[i] += al * v
                    slope[i - d] -= al * v
                }
                if t > 0 && t < n - 1 {
                    // bend(t) = c(t+1) - 2 c(t) + c(t-1) + moved(t+1) - moved(t)
                    let v = moved[i + d] - moved[i]
                    base[(i + d) * band] += be
                    base[i * band] += 4 * be
                    base[(i - d) * band] += be
                    base[i * band + d] -= 2 * be
                    base[(i - d) * band + d] -= 2 * be
                    base[(i - d) * band + 2 * d] += be
                    slope[i + d] += be * v
                    slope[i] -= 2 * be * v
                    slope[i - d] += be * v
                }
            }
        }

        // an even size for every unknown
        var top = 0.0
        for i in 0..<N { top = max(top, base[i * band]) }
        let even = 1 / max(top, 1e-12)
        for i in 0..<base.count { base[i] *= even }
        for i in 0..<N { slope[i] *= even }

        let M = n * m
        if M == 0 {
            // no tunnel: straight to the solution
            var x = slope.map { -$0 }
            factorBand(&base, N, band)
            solveBand(&base, &x, N, band)
            return x
        }
        var c = [Double](repeating: 0, count: N)
        var s = [Double](repeating: 0, count: M), l = [Double](repeating: 0, count: M)
        // the slack starts at the limits themselves (no correction is inside them), the prices small
        var gap0 = 0.0
        for i in 0..<M { s[i] = max(limits.h[i], 1e-4) }
        let price = 1e-4
        for i in 0..<M { l[i] = price / s[i] * 1e-2; gap0 += s[i] * l[i] }

        var fact = [Double](repeating: 0, count: base.count)
        var rd = [Double](repeating: 0, count: N), rp = [Double](repeating: 0, count: M)
        var dc = [Double](repeating: 0, count: N), ds = [Double](repeating: 0, count: M), dl = [Double](repeating: 0, count: M)
        var rc = [Double](repeating: 0, count: M)

        func timesQ(_ x: [Double], _ out: inout [Double]) {
            x.withUnsafeBufferPointer { x in base.withUnsafeBufferPointer { q in out.withUnsafeMutableBufferPointer { o in
                for i in 0..<N { o[i] = 0 }
                for i in 0..<N {
                    let xi = x[i]
                    o[i] += q[i * band] * xi
                    // only every d-th number under the diagonal is there before the limits come in
                    for k in [d, 2 * d] where i + k < N {
                        let q = q[i * band + k]
                        o[i + k] += q * xi
                        o[i] += q * x[i + k]
                    }
                }
            } } }
        }

        /// One step for the given right side of the pairs slack · price.
        func step() {
            // (Q + G' (l / s) G) dc = -(rd + G' ((l · rp - rc) / s))
            limits.g.withUnsafeBufferPointer { g in
                for t in 0..<n {
                    for j in 0..<d { dc[t * d + j] = -rd[t * d + j] }
                    for r in 0..<m {
                        let i = t * m + r
                        let q = (l[i] * rp[i] - rc[i]) / s[i]
                        let gi = i * d
                        for j in 0..<d { dc[t * d + j] -= g[gi + j] * q }
                    }
                }
            }
            solveBand(&fact, &dc, N, band)
            limits.g.withUnsafeBufferPointer { g in
                for t in 0..<n {
                    for r in 0..<m {
                        let i = t * m + r, gi = i * d
                        var gd = 0.0
                        for j in 0..<d { gd += g[gi + j] * dc[t * d + j] }
                        ds[i] = -rp[i] - gd
                        dl[i] = -(rc[i] + l[i] * ds[i]) / s[i]
                    }
                }
            }
        }

        func longest() -> Double {
            var a = 1.0
            for i in 0..<M {
                if ds[i] < 0 { a = min(a, -s[i] / ds[i]) }
                if dl[i] < 0 { a = min(a, -l[i] / dl[i]) }
            }
            return a
        }

        for _ in 0..<60 {
            if isCancelled() { return c }
            timesQ(c, &rd)
            var gap = 0.0, off = 0.0, offD = 0.0
            limits.g.withUnsafeBufferPointer { g in
                for t in 0..<n {
                    for r in 0..<m {
                        let i = t * m + r, gi = i * d
                        var gc = 0.0
                        for j in 0..<d {
                            gc += g[gi + j] * c[t * d + j]
                            rd[t * d + j] += g[gi + j] * l[i]
                        }
                        rp[i] = gc + s[i] - limits.h[i]
                        off = max(off, abs(rp[i]))
                        gap += s[i] * l[i]
                    }
                }
            }
            for i in 0..<N { rd[i] += slope[i]; offD = max(offD, abs(rd[i])) }
            let mu = gap / Double(M)
            if mu < 1e-12 && off < 1e-8 && offD < 1e-10 { break }

            // the matrix with the limits in it, factored
            for i in 0..<base.count { fact[i] = base[i] }
            limits.g.withUnsafeBufferPointer { g in fact.withUnsafeMutableBufferPointer { f in
                for t in 0..<n {
                    for r in 0..<m {
                        let i = t * m + r, gi = i * d
                        let q = l[i] / s[i]
                        for j in 0..<d {
                            let a = g[gi + j] * q
                            if a == 0 { continue }
                            let col = (t * d + j) * band
                            for k in j..<d { f[col + k - j] += a * g[gi + k] }
                        }
                    }
                }
            } }
            factorBand(&fact, N, band)

            // straight for the solution, to see how far it goes
            for i in 0..<M { rc[i] = s[i] * l[i] }
            step()
            let aff = longest()
            var after = 0.0
            for i in 0..<M { after += (s[i] + aff * ds[i]) * (l[i] + aff * dl[i]) }
            let sigma = pow(max(after / max(gap, 1e-300), 0), 3)
            // then with the pairs kept even
            for i in 0..<M { rc[i] = s[i] * l[i] + ds[i] * dl[i] - sigma * mu }
            step()
            let a = min(1, 0.99 * longest())
            for i in 0..<N { c[i] += a * dc[i] }
            for i in 0..<M { s[i] = max(s[i] + a * ds[i], 1e-14); l[i] = max(l[i] + a * dl[i], 1e-18) }
        }
        return c
    }

    // MARK: Banded symmetric matrices (column by column: the diagonal, then what is under it)

    /// Cholesky in place.
    static func factorBand(_ m: inout [Double], _ n: Int, _ band: Int) {
        m.withUnsafeMutableBufferPointer { b in
            let p = b.baseAddress!
            for j in 0..<n {
                let col = p + j * band
                let diag = max(col[0], 1e-14).squareRoot()
                let k = 1 / diag
                col[0] = diag
                let last = min(band - 1, n - 1 - j)
                if last < 1 { continue }
                for i in 1...last { col[i] *= k }
                for i in 1...last {
                    let f = col[i]
                    if f == 0 { continue }
                    let to = p + (j + i) * band
                    let from = col + i
                    let len = last - i + 1
                    var q = 0
                    let v = SIMD4<Double>(repeating: f)
                    while q + 4 <= len {
                        let a = UnsafeRawPointer(to + q).loadUnaligned(as: SIMD4<Double>.self)
                        let b = UnsafeRawPointer(from + q).loadUnaligned(as: SIMD4<Double>.self)
                        UnsafeMutableRawPointer(to + q).storeBytes(of: a - v * b, as: SIMD4<Double>.self)
                        q += 4
                    }
                    while q < len { to[q] -= f * from[q]; q += 1 }
                }
            }
        }
    }

    /// Solves with a factored matrix, in place.
    static func solveBand(_ m: inout [Double], _ x: inout [Double], _ n: Int, _ band: Int) {
        m.withUnsafeBufferPointer { b in x.withUnsafeMutableBufferPointer { x in
            for j in 0..<n {
                let col = j * band
                let v = x[j] / b[col]
                x[j] = v
                let last = min(band - 1, n - 1 - j)
                if last < 1 { continue }
                for i in 1...last { x[j + i] -= b[col + i] * v }
            }
            for j in stride(from: n - 1, through: 0, by: -1) {
                let col = j * band
                var v = x[j]
                let last = min(band - 1, n - 1 - j)
                if last >= 1 { for i in 1...last { v -= b[col + i] * x[j + i] } }
                x[j] = v / b[col]
            }
        } }
    }
}
