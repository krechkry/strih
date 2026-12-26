import AVFoundation
import Foundation
import simd

// The gyro against the picture in the app's own stabilizer (Mac 2.0 18): the same footage, the same settings, both
// measured again from the finished picture.

func gyro(_ c: Clip, focal: Double?, sets: [(String, SteadySettings)], quiet: Bool = false) -> (GyroMotion.Fit, StabMotion)? {
    guard let m = try? SonyMotion(url: c.url) else { print("zadna data"); return nil }
    let name = c.url.deletingPathExtension().lastPathComponent, advice = GyroAdvice(m)
    guard let g = GyroMotion(m, times: c.t, orientation: open(c).4) else { print(name, "snimky nesedi"); return nil }
    let t0 = CFAbsoluteTimeGetCurrent()
    guard let f = g.fit(to: c.motion, typed: focal) else { print(name, "nejde srovnat"); return nil }
    let t1 = CFAbsoluteTimeGetCurrent()
    let a = g.analysis(f.options, cuts: c.motion.cuts)
    let t2 = CFAbsoluteTimeGetCurrent()
    // how well a straight and bent line follows what the gyro says inside a frame, and what it is without that
    print(String(format: "%@ %@ %@ | zbude %3.0f %% rychle %3.0f %% z %5.1f / %4.2f px | ohnisko %@ | nula %5.2f %5.2f %5.2f | %4.0f + %4.0f ms", name, advice.steadyShot.rawValue, advice.answer.rawValue,
                 f.left * 100, f.leftQuick * 100, f.shake * 1080, f.quick * 1080, f.focal.map { String(format: "%.2f", $0) } ?? "psane", f.options.bias.x * 180 / .pi, f.options.bias.y * 180 / .pi, f.options.bias.z * 180 / .pi,
                 (t1 - t0) * 1000, (t2 - t1) * 1000))
    return (f, a)
}

/// Frame by frame: the picture's moves and the gyro's, px of 1080, and how sure the picture is.
func moments(_ c: Clip, _ g: StabMotion) {
    let a = c.motion.frames!, b = g.frames!
    for i in 1..<a.t.count {
        let d = a.moves[i].minus(b.moves[i])
        print(String(format: "%4d %7.3f  sure %.2f  obraz %7.2f %7.2f %6.2f  gyro %7.2f %7.2f %6.2f  rozdil %6.2f", i, a.t[i], a.sure[i], a.moves[i][0] * 1080, a.moves[i][1] * 1080, a.moves[i][2] * 1080,
                     b.moves[i][0] * 1080, b.moves[i][1] * 1080, b.moves[i][2] * 1080, d.size * 1080))
    }
}

/// Shake and sudden changes by two rulers: how the picture says the footage moved, and how the gyro does. Where they agree
/// the picture's is the finer one, in quick swings only the gyro's can be believed.
func rulers(_ c: Clip, _ g: StabMotion, _ sets: [(String, SteadySettings)]) {
    let n = c.t.count, A = c.motion.aspect, dt = (c.t[n - 1] - c.t[0]) / Double(n - 1), name = c.url.deletingPathExtension().lastPathComponent
    guard let r = c.motion.rescued(by: g) else { print(name, "nejde slozit"); return }
    print("LEA \(name) \(GyroMotion.leaves(g, in: c.motion, without: r.lost).map { String(format: "%.2f", $0) } ?? "nil") ztraceno \(r.lost.count) z \(n)")
    let p = measured(c.motion), q = measured(g), mix = measured(r.motion)
    func s(_ x: Result) -> String {
        let a = Scorer.score(x, frames: n, dt: dt, aspect: A, follow: p), b = Scorer.score(x, frames: n, dt: dt, aspect: A, follow: q), m = Scorer.score(x, frames: n, dt: dt, aspect: A, follow: mix)
        return String(format: "%6.2f %5.2f | %6.2f %5.2f | %6.2f %5.2f z%4.1f", a.shake, a.jerk, b.shake, b.jerk, m.shake, m.jerk, a.zoomMost)
    }
    print("RUL \(name) original ztraceno \(r.lost.count) z \(n) :", s(untouched(n)))
    for (k, set) in sets {
        for (w, m) in [("obraz", c.motion!), ("gyro", g), ("spolu", r.motion)] { if let v = m.curve(set) { print("RUL \(name) \(k.replacingOccurrences(of: " ", with: "_")) \(w) :", s(after(v)), v.way.rawValue, String(format: "%.0f%%", v.pressed * 100)) } }
    }
}

/// The third judge: points followed on their own by `gyro-check flow` (full size, there and back), nothing of it comes from
/// the stabilizer's tracker or from the gyro. px of 1080. `lost`: pairs of frames where even it found too little.
func flows(_ c: Clip, _ file: URL, _ list: [Result]) {
    guard let d = try? Data(contentsOf: file) else { print("neni", file.path); return }
    var at = 0, pairs: [[(a: (x: Double, y: Double), b: (x: Double, y: Double))]] = []
    let W = 3840.0, H = 2160.0, n = c.t.count, dt = (c.t[n - 1] - c.t[0]) / Double(n - 1), A = c.motion.aspect
    func f(_ o: Int) -> Double { Double(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: Float.self) }) }
    while at + 4 <= d.count {
        let k = Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: Int32.self) })
        at += 4
        pairs.append((0..<k).map { i in let o = at + i * 16
            return ((x: (f(o) + 0.5 - W / 2) / H, y: (H / 2 - f(o + 4) - 0.5) / H), (x: (f(o + 8) + 0.5 - W / 2) / H, y: (H / 2 - f(o + 12) - 0.5) / H)) })
        at += k * 16
    }
    let m = min(n, pairs.count + 1), name = c.url.deletingPathExtension().lastPathComponent
    for r in list {
        var step = [(Double, Double, Double, Double)?](repeating: nil, count: m)
        step.withUnsafeMutableBufferPointer { s in
            let o = UncheckedBox(s)
            DispatchQueue.concurrentPerform(iterations: m - 1) { k in
                let i = k + 1
                var p: [(x: Double, y: Double, dx: Double, dy: Double)] = []
                for q in pairs[k] {
                    let u = r.target(i - 1, q.a), v = r.target(i, q.b)
                    if abs(v.x) < A / 2, abs(v.y) < 0.5 { p.append((v.x, v.y, v.x - u.x, v.y - u.y)) }
                }
                guard p.count >= 20 else { return }
                var fit = (Blind.median(p.map(\.dx)), Blind.median(p.map(\.dy)), 0.0, 0.0)   // shift, turn, zoom
                for _ in 0..<12 {
                    let off = p.map { hypot($0.dx - fit.0 + fit.2 * $0.y - fit.3 * $0.x, $0.dy - fit.1 - fit.2 * $0.x - fit.3 * $0.y) }, s = max(Blind.median(off) * 1.5, 1e-5)
                    var M = [Double](repeating: 0, count: 16), b = [0.0, 0, 0, 0]
                    for (j, e) in off.enumerated() {
                        let w0 = 1 / (1 + e * e / (s * s)), w = w0 * w0, x = p[j].x, y = p[j].y
                        for (row, z) in [([1, 0, -y, x], p[j].dx), ([0, 1, x, y], p[j].dy)] { for g in 0..<4 { b[g] += w * row[g] * z; for h in 0..<4 { M[g * 4 + h] += w * row[g] * row[h] } } }
                    }
                    for g in 0..<4 { let q = 1 / max(M[g * 5], 1e-18); for h in 0..<4 { M[g * 4 + h] *= q }; b[g] *= q; for l in 0..<4 where l != g { let z = M[l * 4 + g]; for h in 0..<4 { M[l * 4 + h] -= z * M[g * 4 + h] }; b[l] -= z * b[g] } }
                    fit = (b[0], b[1], b[2], b[3])
                }
                o.value[i] = fit
            }
        }
        let bad = step.dropFirst().filter { $0 == nil }.count
        // over a hole it goes on evenly
        var last = (0.0, 0.0, 0.0, 0.0)
        let whole = step.map { s -> (Double, Double, Double, Double) in if let s { last = s }; return last }
        var hi = 0.0, je = 0.0, count = 0.0, jumps = 0.0, worst: [Double] = []
        for y in [-0.36, 0, 0.36] { for x in [-0.36 * A, 0, 0.36 * A] {
            var px = [0.0], py = [0.0]
            for i in 1..<m { let s = whole[i]; px.append(px[i - 1] + s.0 - s.2 * y + s.3 * x); py.append(py[i - 1] + s.1 + s.2 * x + s.3 * y) }
            let sx = Scorer.smooth(px, dt), sy = Scorer.smooth(py, dt)
            for i in 0..<m { hi += pow(px[i] - sx[i], 2) + pow(py[i] - sy[i], 2); count += 1 }
            for i in 2..<m where step[i] != nil && step[i - 1] != nil { let e = hypot(px[i] - 2 * px[i - 1] + px[i - 2], py[i] - 2 * py[i - 1] + py[i - 2]); je += e * e; jumps += 1; worst.append(e) }
        } }
        worst.sort()
        print("FLO \(name) \(r.name.replacingOccurrences(of: " ", with: "_")) :" + String(format: " otres %7.2f trhnuti %6.2f p99 %6.2f median %5.3f diry %d", (hi / count).squareRoot() * 1080, (je / max(jumps, 1)).squareRoot() * 1080, worst[worst.count * 99 / 100] * 1080, worst[worst.count / 2] * 1080, bad))
    }
}

/// How long and how much memory the gyro of a long shot takes: read, lined up with a picture made from it, put together.
func long(_ file: URL, from: Double, to: Double) {
    func memory() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1e6
    }
    var last = CFAbsoluteTimeGetCurrent()
    func say(_ what: String) { let now = CFAbsoluteTimeGetCurrent(); print(String(format: "%-28@ %6.2f s, ted %5.0f MB", what as NSString, now - last, memory())); last = now }
    say("zacatek")
    let m = try! SonyMotion(url: file, part: from...to)
    say("precteno \(m.frames.count) snimku")
    let t = m.frames.map(\.time), g = GyroMotion(m, times: t)!
    var o = CameraPath.Options()
    o.bias = SIMD3(-0.02, 0.004, 0.003)
    var f = g.analysis(o).frames!
    say("pohyb a radky")
    var s: UInt64 = 7
    for i in 1..<f.moves.count { for j in 0..<8 { s = s &* 6364136223846793005 &+ 1442695040888963407; f.moves[i][j] += 0.0001 * (Double(s >> 33) / Double(1 << 30) - 1) } }
    let picture = StabMotion(aspect: g.aspect, t: f.t, moves: f.moves, sure: f.sure, cuts: [], readout: g.readout)
    last = CFAbsoluteTimeGetCurrent()
    let fit = g.fit(to: picture)!
    say(String(format: "srovnano, zbude %.0f %%", fit.left * 100))
    let own = g.analysis(fit.options)
    say("zaznam z gyra")
    let r = picture.rescued(by: own)!
    say("slozeno, ztraceno \(r.lost.count)")
}
