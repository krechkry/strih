import AVFoundation
import Foundation
import simd
import SonyMotion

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
