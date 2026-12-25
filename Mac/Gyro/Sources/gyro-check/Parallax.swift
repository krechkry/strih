import Foundation
import simd
import SonyMotion

/// Splits what is left after the gyro into two parts: near things sliding against far ones because the camera also travelled
/// (no gyro can know that), and real mistakes of the turning.
///
/// A still thing seen from two places can only slide along one line, the one that points to where the camera went.
/// Everything across that line is a mistake of the turning, whatever the distance of the thing is.
enum Parallax {
    struct Step {
        /// Direction the camera travelled in the room (length 1) and the turning that is missing, radians.
        var way: SIMD3<Double>
        var turn: SIMD3<Double>
        /// Typical miss across the line before and after the missing turning is added, radians.
        var across: Double
        var acrossAfter: Double
        /// How far the things slid along the line, radians, in the middle and at the near end (nine tenths).
        var along: Double
        var near: Double
    }

    struct Sight { var a: SIMD3<Double>; var b: SIMD3<Double> }

    static func sights(_ path: CameraPath, _ pair: [Match], _ n: Int) -> [Sight] {
        pair.map { m in
            let a = SIMD2(Double(m.from.x), Double(m.from.y)), b = SIMD2(Double(m.to.x), Double(m.to.y))
            return Sight(a: path.orientation(path.time(frame: n, row: a.y)).act(path.ray(a, frame: n)),
                         b: path.orientation(path.time(frame: n + 1, row: b.y)).act(path.ray(b, frame: n + 1)))
        }
    }

    static func across(_ s: Sight, _ way: SIMD3<Double>, _ turn: SIMD3<Double>) -> Double {
        let b = s.b + simd_cross(turn, s.b)
        return simd_dot(way, simd_cross(s.a, b)) / max(simd_length(simd_cross(way, s.a)), 0.05)
    }

    static func along(_ s: Sight, _ way: SIMD3<Double>, _ turn: SIMD3<Double>) -> Double {
        let b = s.b + simd_cross(turn, s.b), back = -(way - simd_dot(way, s.a) * s.a)
        return simd_dot(b - s.a, simd_normalize(back))
    }

    static func median(_ v: [Double]) -> Double { Regress.median(v) }

    /// `free` also looks for the missing turning. Nil when there are too few points.
    static func fit(_ sights: [Sight], free: Bool, start: SIMD3<Double>? = nil) -> Step? {
        guard sights.count >= 30 else { return nil }
        // the lowest typical miss from several directions, then a careful fit from the best of them
        var starts: [SIMD3<Double>] = [SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(-1, 0, 1), SIMD3(0, 1, 1), SIMD3(0, -1, 1), SIMD3(1, 1, 0), SIMD3(1, -1, 0)]
        if let start { starts.append(start) }
        var best: (cost: Double, way: SIMD3<Double>, turn: SIMD3<Double>)?
        for first in starts {
            var way = simd_normalize(first), turn = SIMD3<Double>()
            var cost = Double.infinity
            for _ in 0..<12 {
                let miss = sights.map { across($0, way, turn) }
                let scale = max(1e-6, 1.48 * median(miss.map(abs)))
                let u = simd_normalize(simd_cross(way, abs(way.x) < 0.8 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0))), v = simd_cross(way, u)
                let size = free ? 5 : 2
                var rows: [[Double]] = [], ys: [Double] = [], ws: [Double] = []
                cost = 0
                for (s, r) in zip(sights, miss) {
                    let x = r / (2.5 * scale), w = 1 / (1 + x * x)
                    cost += x * x * w
                    let b = s.b + simd_cross(turn, s.b), c = simd_cross(s.a, b), long = max(simd_length(simd_cross(way, s.a)), 0.05)
                    // moving the direction also changes the length below the line
                    let flat = -(simd_dot(way, s.a)) / (long * long)
                    func d(_ e: SIMD3<Double>) -> Double { simd_dot(e, c) / long - r * flat * simd_dot(e, s.a) }
                    var row = [d(u), d(v)]
                    if free { let g = (way * simd_dot(s.a, s.b) - simd_dot(way, s.b) * s.a) / long; row += [g.x, g.y, g.z] }
                    rows.append(row); ys.append(-r); ws.append(w * w)
                }
                _ = size
                let step = Regress.solve(rows, ys, ws)
                let turned = u * step[0] + v * step[1]
                way = simd_normalize(way + turned * min(1, 0.5 / max(simd_length(turned), 1e-9)))
                if free { turn += SIMD3(step[2], step[3], step[4]) }
            }
            // the same yardstick for all starts: the typical miss
            let typical = median(sights.map { abs(across($0, way, turn)) })
            if best == nil || typical < best!.cost { best = (typical, way, turn) }
        }
        guard var found = best else { return nil }
        if median(sights.map { along($0, found.way, found.turn) }) < 0 { found.way = -found.way }
        let slid = sights.map { along($0, found.way, found.turn) }.sorted()
        return Step(way: found.way, turn: found.turn, across: median(sights.map { abs(across($0, found.way, SIMD3())) }), acrossAfter: found.cost,
                    along: slid[slid.count / 2], near: slid[slid.count * 9 / 10])
    }

    /// Focal length and bending of a lens that says nothing about itself, from the across misses of frames that turn a lot.
    /// Travelling does not disturb it. Returns the sum of robust misses for every pair of values.
    static func lensCosts(_ m: SonyMotion, _ pairs: [[Match]], focals: [Double], bends: [Double]) -> (costs: [[Double]], turning: Double) {
        var o = Judge.asWritten(m, pairs, focal: focals[focals.count / 2])
        let path = CameraPath(m, o)
        let turns = pairs.indices.map { n -> Double in
            guard n + 1 < m.frames.count, pairs[n].count >= 60 else { return 0 }
            return (path.orientation(path.time(frame: n, row: 1080)).inverse * path.orientation(path.time(frame: n + 1, row: 1080))).angle
        }
        let picks = turns.indices.sorted { turns[$0] > turns[$1] }.prefix(100).filter { turns[$0] > 0.0005 }
        guard picks.count > 20 else { return ([], 0) }
        var costs: [[Double]] = []
        for focal in focals {
            var line: [Double] = []
            for bend in bends {
                o.focal = focal; o.bend = bend
                var here = path; here.options = o
                let ready = here
                var miss = [Double](repeating: 0, count: picks.count)
                miss.withUnsafeMutableBufferPointer { slots in
                    let slots = UncheckedBox(slots)
                    DispatchQueue.concurrentPerform(iterations: picks.count) { k in
                        slots.value[k] = fit(sights(ready, pairs[picks[k]], picks[k]), free: false)?.across ?? 0
                    }
                }
                line.append(miss.reduce(0, +) / Double(picks.count) * m.focalPixels(m.frames[0], focal: focal).x)
            }
            costs.append(line)
        }
        return (costs, picks.map { turns[$0] }.reduce(0, +) / Double(picks.count))
    }

    /// Where on the picture the across miss sits: by distance from the middle, ten rings to the corner.
    /// `out` is the part of what is left that points away from the middle per pixel of the picture's own movement there.
    static func rings(_ path: CameraPath, _ pairs: [[Match]]) -> [Double] {
        var lists = [[Double]](repeating: [], count: 10)
        let m = path.motion, size = SIMD2(Double(m.width), Double(m.height)), f = m.focalPixels(m.frames[0], focal: path.focal(0)).x
        for n in stride(from: 0, to: min(pairs.count, m.frames.count - 1), by: max(1, pairs.count / 200)) {
            let s = sights(path, pairs[n], n)
            guard let step = fit(s, free: false) else { continue }
            for (p, sight) in zip(pairs[n], s) {
                let r = simd_length(SIMD2(Double(p.from.x), Double(p.from.y)) - size / 2) / simd_length(size / 2)
                lists[min(9, Int(r * 10))].append(abs(across(sight, step.way, SIMD3())) * f)
            }
        }
        return lists.map { $0.count > 30 ? median($0) : .nan }
    }

    /// Regression of the leftovers on the movement of the sensor, five by three places. Numbers are pixels per pixel of the sensor movement.
    static func field(_ path: CameraPath, _ pairs: [[Match]]) {
        let m = path.motion, columns = 5, rows = 3
        var cells = [(xx: Double, yy: Double, xy: Double, a: SIMD2<Double>, b: SIMD2<Double>, left: Double, n: Double)](repeating: (0, 0, 0, SIMD2(), SIMD2(), 0, 0), count: 15)
        var moved: [SIMD2<Double>] = []
        for n in pairs.indices where n + 1 < m.frames.count {
            let px = m.scale(m.frames[n]) / m.frames[n].pitch
            moved.append((path.sensor(path.time(frame: n + 1, row: 1080)).shift - path.sensor(path.time(frame: n, row: 1080)).shift) * px)
        }
        for n in moved.indices {
            let d = moved[n]
            for p in pairs[n] {
                guard let q = path.follow(SIMD2(Double(p.from.x), Double(p.from.y)), from: n, to: n + 1, row: Double(p.to.y)) else { continue }
                let e = SIMD2(Double(p.to.x), Double(p.to.y)) - q
                guard simd_length(e) < 8 else { continue }
                let i = min(rows - 1, Int(Double(p.from.y) / Double(m.height) * 3)) * columns + min(columns - 1, Int(Double(p.from.x) / Double(m.width) * 5))
                cells[i].xx += d.x * d.x; cells[i].yy += d.y * d.y; cells[i].xy += d.x * d.y
                cells[i].a += e * d.x; cells[i].b += e * d.y; cells[i].left += simd_length_squared(e); cells[i].n += 1
            }
        }
        for row in 0..<rows {
            print("   ", (0..<columns).map { c -> String in
                let k = cells[row * columns + c], det = k.xx * k.yy - k.xy * k.xy
                guard k.n > 200, det > 0 else { return "      -      " }
                let gx = (k.a * k.yy - k.b * k.xy) / det, gy = (k.b * k.xx - k.a * k.xy) / det
                return String(format: "[x: %+.3f %+.3f y: %+.3f %+.3f]", gx.x, gx.y, gy.x, gy.y)
            }.joined(separator: " "))
        }
        print("    sensor moves", String(format: "%.2f px a frame", (moved.map(simd_length_squared).reduce(0, +) / Double(moved.count)).squareRoot()))
    }

    struct Split {
        var total = Judge.Shake(), mistake = Judge.Shake(), travel = Judge.Shake(), far = Judge.Shake()
        var raw = Judge.Shake()
        /// Typical miss across the line in pixels of the full picture, and how fast near things slide, picture widths a second.
        var across = 0.0, speed = 0.0
        var steps: [Step?] = []
        /// How far the camera went, in distances of the middle thing in the picture: straight from start to end, and all the way along.
        var travelled: (net: Double, sum: Double) {
            // a tenth of a second at a time, single frames are mostly noise
            var at = SIMD3<Double>(), sum = 0.0, part = SIMD3<Double>(), count = 0
            for s in steps { if let s { part += s.way * s.along }; count += 1; if count == 10 { at += part; sum += simd_length(part); part = SIMD3(); count = 0 } }
            return (simd_length(at), sum)
        }
    }

    static func steps(_ path: CameraPath, _ pairs: [[Match]], free: Bool = true, every: Int = 1) -> [Step?] {
        var out = [Step?](repeating: nil, count: pairs.count)
        out.withUnsafeMutableBufferPointer { slots in
            let slots = UncheckedBox(slots)
            DispatchQueue.concurrentPerform(iterations: pairs.count) { n in
                guard n % every == 0, n + 1 < path.motion.frames.count else { return }
                slots.value[n] = fit(sights(path, pairs[n], n), free: free)
            }
        }
        return out
    }

    /// The missing turning as a movement of the picture.
    static func asMove(_ path: CameraPath, _ n: Int, _ turn: SIMD3<Double>, _ center: SIMD2<Double>) -> (move: SIMD2<Double>, turn: Double, zoom: Double)? {
        let q = path.orientation(path.time(frame: n + 1, row: center.y)), angle = simd_length(turn)
        guard angle > 1e-15 else { return (SIMD2(), 0, 0) }
        let back = simd_quatd(angle: -angle, axis: turn / angle)
        func moved(_ p: SIMD2<Double>) -> SIMD2<Double>? { path.pixel(q.inverse.act(back.act(q.act(path.ray(p, frame: n + 1)))), frame: n + 1, row: p.y).map { $0 - p } }
        guard let a = moved(center), let b = moved(center + SIMD2(600, 0)), let c = moved(center - SIMD2(600, 0)) else { return nil }
        return (a, (b.y - c.y) / 1200, 0)
    }

    static func split(_ path: CameraPath, _ pairs: [[Match]]) -> Split {
        let m = path.motion, size = SIMD2(Double(m.width), Double(m.height)), center = (size - 1) / 2
        let seen = Judge.leftovers(nil, pairs, center: center)
        let total = zip(Judge.leftovers(path, pairs, center: center), seen).map { $1 == nil ? nil : $0 }
        let steps = steps(path, pairs)
        var out = Split()
        out.steps = steps
        let mistakes = steps.indices.map { n in total[n] == nil ? nil : steps[n].flatMap { asMove(path, n, $0.turn, center) } }
        let travel = zip(total, mistakes).map { t, e -> (move: SIMD2<Double>, turn: Double, zoom: Double)? in
            guard let t, let e else { return nil }
            return (t.move - e.move, t.turn - e.turn, t.zoom)
        }
        func shake(_ v: [(move: SIMD2<Double>, turn: Double, zoom: Double)?]) -> Judge.Shake { Judge.shake(v, fps: m.fps, size: size) }
        out.raw = shake(seen); out.total = shake(total); out.mistake = shake(mistakes); out.travel = shake(travel)
        out.far = shake(farOnly(path, pairs, steps, center).enumerated().map { total[$0.offset] == nil ? nil : $0.element })
        let f = m.focalPixels(m.frames[0], focal: path.focal(0)).x
        out.across = median(steps.compactMap { $0?.across }) * f
        out.speed = median(steps.compactMap { $0?.near }) * f / size.x * m.fps
        return out
    }

    /// What is left on the far quarter of the picture. Which places are far is asked from other frames than the judged one,
    /// otherwise the quietest points would be picked and the answer would always be good.
    static func farOnly(_ path: CameraPath, _ pairs: [[Match]], _ steps: [Step?], _ center: SIMD2<Double>) -> [(move: SIMD2<Double>, turn: Double, zoom: Double)?] {
        let cell = 160.0, columns = Int(Double(path.motion.width) / cell) + 1, rows = Int(Double(path.motion.height) / cell) + 1
        let reach = max(3, Int(path.motion.fps / 5))
        var maps = [[Double]](repeating: [], count: pairs.count)
        maps.withUnsafeMutableBufferPointer { slots in
            let slots = UncheckedBox(slots)
            DispatchQueue.concurrentPerform(iterations: pairs.count) { n in
                var map = [Double](repeating: .nan, count: columns * rows)
                if n + 1 < path.motion.frames.count, let step = steps[n], step.along > 1e-6 {
                    var lists = [[Double]](repeating: [], count: columns * rows)
                    for (m, s) in zip(pairs[n], sights(path, pairs[n], n)) {
                        lists[Int(Double(m.from.y) / cell) * columns + Int(Double(m.from.x) / cell)].append(along(s, step.way, step.turn) / step.along)
                    }
                    for (i, l) in lists.enumerated() where !l.isEmpty { map[i] = median(l) }
                }
                slots.value[n] = map
            }
        }
        var out = [(move: SIMD2<Double>, turn: Double, zoom: Double)?](repeating: nil, count: pairs.count)
        out.withUnsafeMutableBufferPointer { slots in
            let slots = UncheckedBox(slots), maps = maps
            DispatchQueue.concurrentPerform(iterations: pairs.count) { n in
                guard n + 1 < path.motion.frames.count else { return }
                var depth: [(Match, Double)] = []
                for m in pairs[n] {
                    let c = Int(Double(m.from.y) / cell) * columns + Int(Double(m.from.x) / cell)
                    var near: [Double] = []
                    for k in max(0, n - reach)...min(pairs.count - 1, n + reach) where abs(k - n) > 1 && !maps[k].isEmpty && !maps[k][c].isNaN { near.append(maps[k][c]) }
                    if near.count >= 3 { depth.append((m, median(near))) }
                }
                guard depth.count >= 60 else { return }
                let far = depth.sorted { $0.1 < $1.1 }.prefix(max(30, depth.count / 4)).map(\.0)
                let rest = far.compactMap { m -> Match? in
                    guard let p = path.follow(SIMD2(Double(m.from.x), Double(m.from.y)), from: n, to: n + 1, row: Double(m.to.y)) else { return nil }
                    return Match(from: m.to, to: m.to + SIMD2<Float>(Float(Double(m.to.x) - p.x), Float(Double(m.to.y) - p.y)))
                }
                slots.value[n] = Regress.whole(rest, center: center).map { ($0.move, $0.turn, 0) }
            }
        }
        return out
    }

    /// A made up walk through a made up room with the turning of a real clip: what the method itself gets wrong.
    static func selfTest(_ path: CameraPath, _ pairs: [[Match]], noise: Double, speed: Double, wrong: SIMD3<Double>) -> (Split, truth: Judge.Shake) {
        let m = path.motion
        var dice = Dice(seed: 7)
        // a room: floor, ceiling and walls around the camera, metres
        func distance(_ d: SIMD3<Double>, _ at: SIMD3<Double>) -> Double {
            var far = 30.0
            for (axis, low, high) in [(0, -2.5, 3.0), (1, -1.3, 1.4), (2, -2.0, 9.0)] {
                if d[axis] > 1e-6 { far = min(far, (high - at[axis]) / d[axis]) } else if d[axis] < -1e-6 { far = min(far, (low - at[axis]) / d[axis]) }
            }
            return max(0.3, far)
        }
        func place(_ t: Double) -> SIMD3<Double> {
            SIMD3(0.02 * sin(2 * .pi * 0.9 * t), 0.02 * sin(2 * .pi * 1.8 * t), min(speed * t, 6)) }
        // the wrong turning swings a few times a second, so that it counts as shake
        func slip(_ t: Double) -> SIMD3<Double> { wrong * sin(2 * .pi * 3 * t) }
        var fake: [[Match]] = []
        var errors: [(move: SIMD2<Double>, turn: Double, zoom: Double)?] = []
        let center = SIMD2(Double(m.width) - 1, Double(m.height) - 1) / 2
        for n in pairs.indices where n + 1 < m.frames.count {
            var list: [Match] = []
            for p in pairs[n] {
                let from = SIMD2(Double(p.from.x), Double(p.from.y)), ta = path.time(frame: n, row: from.y)
                let d = path.orientation(ta).act(path.ray(from, frame: n)), a = place(ta), point = a + d * distance(d, a)
                var row = from.y, to = from
                for _ in 0..<4 {
                    let tb = path.time(frame: n + 1, row: row), s = slip(tb) - slip(ta), l = simd_length(s)
                    var v = simd_normalize(point - place(tb))
                    if l > 1e-12 { v = simd_quatd(angle: -l, axis: s / l).act(v) }
                    guard let q = path.pixel(path.orientation(tb).inverse.act(v), frame: n + 1, row: row) else { break }
                    to = q; row = q.y
                }
                list.append(Match(from: p.from, to: SIMD2<Float>(Float(to.x + noise * dice.bell()), Float(to.y + noise * dice.bell()))))
            }
            fake.append(list)
            errors.append(asMove(path, n, slip(path.time(frame: n + 1, row: center.y)) - slip(path.time(frame: n, row: center.y)), center))
        }
        return (split(path, fake), Judge.shake(errors, fps: m.fps, size: SIMD2(Double(m.width), Double(m.height))))
    }

    struct Dice {
        var state: UInt64
        init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 }
        mutating func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state >> 11) / Double(1 << 53)
        }
        mutating func bell() -> Double { (-2 * log(max(next(), 1e-12))).squareRoot() * cos(2 * .pi * next()) }
    }
}
