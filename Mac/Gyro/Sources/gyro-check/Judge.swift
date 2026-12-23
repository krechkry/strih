import Foundation
import SonyMotion

/// How much of the shake is left when the picture is straightened by the recorded movement alone.
enum Judge {
    /// Points that hold still in the room are not known, so everything is judged by what most of the picture does.
    static func leftovers(_ path: CameraPath?, _ pairs: [[Match]], center: SIMD2<Double>, every: Int = 1)
        -> [(move: SIMD2<Double>, turn: Double, zoom: Double)?] {
        var out = [(move: SIMD2<Double>, turn: Double, zoom: Double)?](repeating: nil, count: pairs.count)
        out.withUnsafeMutableBufferPointer { slots in
            let slots = UncheckedBox(slots)
            DispatchQueue.concurrentPerform(iterations: pairs.count) { n in
                guard n % every == 0 else { return }
                let pair = pairs[n]
                let rest: [Match]
                if let path {
                    guard n + 1 < path.motion.frames.count else { return }
                    rest = pair.compactMap { m in
                        guard let p = path.follow(SIMD2(Double(m.from.x), Double(m.from.y)), from: n, to: n + 1, row: Double(m.to.y)) else { return nil }
                        // what is left, hung on the place where the point is now
                        let e = SIMD2(Double(m.to.x), Double(m.to.y)) - p
                        return Match(from: m.to, to: m.to + SIMD2<Float>(Float(e.x), Float(e.y)))
                    }
                } else { rest = pair }
                slots.value[n] = Regress.whole(rest, center: center)
            }
        }
        return out
    }

    struct Shake { var all = 0.0; var fast = 0.0; var perFrame = 0.0; var bad = 0 }

    /// Adds the small movements up to a path of nine places over the picture and takes the smooth part of it away.
    /// `all` keeps what is faster than about a second, `fast` what is faster than about a quarter of it. Pixels of the full picture.
    static func shake(_ rest: [(move: SIMD2<Double>, turn: Double, zoom: Double)?], fps: Double, size: SIMD2<Double>) -> Shake {
        var out = Shake()
        out.bad = rest.filter { $0 == nil }.count
        var sumAll = 0.0, sumFast = 0.0, sumStep = 0.0, count = 0.0
        for gx in [-0.4, 0, 0.4] {
            for gy in [-0.4, 0, 0.4] {
                let p = SIMD2(gx * size.x, gy * size.y)
                var at = SIMD2<Double>(), way = [at]
                for r in rest {
                    if let r { at += r.move + SIMD2(r.zoom * p.x - r.turn * p.y, r.zoom * p.y + r.turn * p.x); }
                    way.append(at)
                }
                for (i, r) in rest.enumerated() where r != nil { let d = way[i + 1] - way[i]; sumStep += (d * d).sum() }
                let slow = smooth(way, sigma: 0.25 * fps), quick = smooth(way, sigma: 0.06 * fps)
                for i in way.indices {
                    let a = way[i] - slow[i], b = way[i] - quick[i]
                    sumAll += (a * a).sum(); sumFast += (b * b).sum(); count += 1
                }
            }
        }
        out.all = (sumAll / count).squareRoot(); out.fast = (sumFast / count).squareRoot(); out.perFrame = (sumStep / count).squareRoot()
        return out
    }

    static func smooth(_ v: [SIMD2<Double>], sigma: Double) -> [SIMD2<Double>] {
        let r = Int((3 * sigma).rounded(.up))
        let k = (-r...r).map { exp(-0.5 * Double($0 * $0) / (sigma * sigma)) }
        return v.indices.map { i in
            // a straight line fitted under the bell, so that the ends do not lie
            var s0 = 0.0, s1 = 0.0, s2 = 0.0, a = SIMD2<Double>(), b = SIMD2<Double>()
            for (j, w) in k.enumerated() {
                let x = Double(j - r), at = i + j - r
                guard at >= 0, at < v.count else { continue }
                s0 += w; s1 += w * x; s2 += w * x * x; a += w * v[at]; b += w * x * v[at]
            }
            let det = s0 * s2 - s1 * s1
            return det > 1e-9 ? (s2 * a - s1 * b) / det : a / s0
        }
    }

    /// Typical miss of single points, for finding the unknown numbers.
    static func cost(_ path: CameraPath, _ pairs: [[Match]], every: Int) -> Double {
        let picks = Array(stride(from: 0, to: min(pairs.count, path.motion.frames.count - 1), by: every))
        var costs = [Double](repeating: 0, count: picks.count)
        costs.withUnsafeMutableBufferPointer { slots in
            let slots = UncheckedBox(slots)
            DispatchQueue.concurrentPerform(iterations: picks.count) { k in
                let n = picks[k]
                var sum = 0.0, count = 0.0
                for m in pairs[n] {
                    guard let p = path.follow(SIMD2(Double(m.from.x), Double(m.from.y)), from: n, to: n + 1, row: Double(m.to.y)) else { continue }
                    let e = SIMD2(Double(m.to.x), Double(m.to.y)) - p
                    let d = (e * e).sum()
                    sum += d / (d + 4); count += 1          // far misses count the same, they are moving things
                }
                slots.value[k] = count > 0 ? sum / count : 0
            }
        }
        return costs.reduce(0, +) / Double(max(costs.count, 1))
    }

    /// Finds the best delay, focal length and reading speed one after another.
    static func tune(_ m: SonyMotion, _ pairs: [[Match]], _ start: CameraPath.Options, delay: Bool = true, focal: Bool = true, readout: Bool = false) -> CameraPath.Options {
        var o = start
        let every = max(1, pairs.count / 120)
        let base = CameraPath(m, o)
        func value(_ o: CameraPath.Options) -> Double { var p = base; p.options = o; return cost(p, pairs, every: every) }
        func search(_ key: WritableKeyPath<CameraPath.Options, Double>, _ span: Double, _ parts: Int) {
            let middle = o[keyPath: key]
            var best = (value(o), middle)
            for i in -parts...parts { var t = o; t[keyPath: key] = middle + span * Double(i) / Double(parts); let v = value(t); if v < best.0 { best = (v, t[keyPath: key]) } }
            o[keyPath: key] = best.1
        }
        for (d, f, r) in [(0.012, 0.3, 0.3), (0.004, 0.1, 0.15), (0.0015, 0.03, 0.05), (0.0005, 0.01, 0.02)] {
            if delay { search(\.delay, d, 8) }
            if focal { search(\.focalScale, f * o.focalScale, 8) }
            if readout { search(\.readoutScale, r, 6) }
        }
        return o
    }

    /// The gyro's zero, from what is left between frames in the middle of the picture.
    static func bias(_ m: SonyMotion, _ pairs: [[Match]], _ o: CameraPath.Options) -> SIMD3<Double> {
        let center = SIMD2(Double(m.width) - 1, Double(m.height) - 1) / 2
        let path = CameraPath(m, o)
        let rest = leftovers(path, pairs, center: center, every: pairs.count > 800 ? 2 : 1)
        var x: [Double] = [], y: [Double] = [], z: [Double] = []
        for (n, r) in rest.enumerated() {
            guard let r, n + 1 < m.frames.count else { continue }
            // the same exposure written twice says nothing
            if m.frames[n + 1].time + m.frames[n + 1].start - m.frames[n].time - m.frames[n].start < 0.5 / m.fps { continue }
            let f = m.focalPixels(m.frames[n], focal: path.focal(n))
            x.append(r.move.x / f.x * m.fps); y.append(r.move.y / f.y * m.fps); z.append(r.turn * m.fps)
        }
        // the picture goes (+y, -x, -z) of the gyro
        return o.bias + SIMD3(Regress.median(y), -Regress.median(x), Regress.median(z))
    }

    static func settle(_ m: SonyMotion, _ pairs: [[Match]], _ start: CameraPath.Options, readout: Bool = false) -> CameraPath.Options {
        var o = start
        for _ in 0..<3 {
            o.bias = bias(m, pairs, o)
            o = tune(m, pairs, o, readout: readout)
        }
        o.bias = bias(m, pairs, o)
        return o
    }

    /// Nothing fitted to the picture but the gyro's zero, the way an app would do it.
    static func asWritten(_ m: SonyMotion, _ pairs: [[Match]], focal: Double?) -> CameraPath.Options {
        var o = CameraPath.Options()
        o.focal = m.frames[0].focal == nil ? focal : nil
        for _ in 0..<3 { o.bias = bias(m, pairs, o) }
        return o
    }

    struct Verdict { var raw = Shake(), gyro = Shake(), all = Shake(), noRoll = Shake(); var bias = SIMD3<Double>(); var kept = 0.0 }

    static func verdict(_ m: SonyMotion, _ pairs: [[Match]], focal: Double?) -> Verdict {
        let size = SIMD2(Double(m.width), Double(m.height)), center = (size - 1) / 2
        let o = asWritten(m, pairs, focal: focal)
        let seen = leftovers(nil, pairs, center: center)
        func with(_ shift: Bool, _ roll: Bool) -> Shake {
            var v = o; v.sensorShift = shift; v.sensorRoll = roll
            // judged on the same pairs of frames everywhere
            let rest = zip(leftovers(CameraPath(m, v), pairs, center: center), seen).map { $1 == nil ? nil : $0 }
            return shake(rest, fps: m.fps, size: size)
        }
        return Verdict(raw: shake(seen, fps: m.fps, size: size), gyro: with(false, false), all: with(true, true), noRoll: with(true, false),
                       bias: o.bias, kept: 1 - Double(seen.filter { $0 == nil }.count) / Double(max(seen.count, 1)))
    }

    static func run(_ m: SonyMotion, _ pairs: [[Match]], focal: Double?) {
        let size = SIMD2(Double(m.width), Double(m.height)), center = (size - 1) / 2
        let raw = shake(leftovers(nil, pairs, center: center), fps: m.fps, size: size)
        print(m.file, String(format: "%.2f fps, picture alone: shake %.1f px, fast %.2f px, step %.2f px, unusable pairs %d of %d", m.fps, raw.all, raw.fast, raw.perFrame, raw.bad, pairs.count))
        var start = CameraPath.Options()
        start.focal = focal
        for table in [false, true] where !table || m.frames[0].lens != nil {
            var o = start
            o.lensTable = table
            let best = settle(m, pairs, o, readout: true)
            print("   bias deg/s", best.bias * 180 / .pi)
            for (name, shift, roll) in [("gyro", false, false), ("+shift", true, false), ("+shift+roll", true, true), ("+roll", false, true)] {
                var v = best
                v.sensorShift = shift; v.sensorRoll = roll
                let s = shake(leftovers(CameraPath(m, v), pairs, center: center), fps: m.fps, size: size)
                print(String(format: "   %@ %-12@ shake %6.1f px (%3.0f %%)  fast %6.2f px (%3.0f %%)  step %5.2f  delay %.2f ms focal x%.3f readout x%.2f cost %.4f", table ? "table" : "plain", name as NSString,
                             s.all, 100 * s.all / raw.all, s.fast, 100 * s.fast / raw.fast, s.perFrame, v.delay * 1000, v.focalScale, v.readoutScale,
                             cost(CameraPath(m, v), pairs, every: max(1, pairs.count / 120))))
            }
        }
    }
}
