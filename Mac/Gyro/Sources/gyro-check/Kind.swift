import Foundation
import SonyMotion

/// What the person with the camera was doing, from the gyro and the accelerometer alone: a hint for choosing clips.
enum Kind {
    static func run(_ files: [URL]) throws {
        for url in files {
            let m = try SonyMotion(url: url, accel: true), f = m.frames
            let gyro = f.map { $0.turning }
            var zero = SIMD3<Double>()
            for i in 0..<3 { let s = gyro.map { $0[i] }.sorted(); zero[i] = s[s.count / 2] }
            let (steps, rhythm, rate) = steps(m)
            let deg = 180 / Double.pi
            let yaw = gyro.map(\.y).reduce(0, +) / m.fps * deg, pitch = gyro.map(\.x).reduce(0, +) / m.fps * deg
            var fastest = 0.0
            for i in gyro.indices where i + Int(m.fps / 2) < gyro.count {
                let w = gyro[i..<(i + Int(m.fps / 2))].map(\.y).reduce(0, +) / (m.fps / 2) * deg
                fastest = max(fastest, abs(w - zero.y * deg))
            }
            print(m.file, String(format: "%.0f fps %.0f s  f %.0f  exp %.1f  lens %@  body %@  crop %.2f | accel %.3f g, steps %.3f g at %.1f Hz | turned yaw %.0f pitch %.0f deg, fastest yaw %.0f deg/s",
                                 m.fps, m.duration, f[0].focal ?? 0, f[0].exposure * 1000, f[0].lensShiftMissing ? "SILENT" : "ok", f[0].stabilizerFlag == 1 ? "OFF" : "on",
                                 f[0].sensor.x / f[0].cropSize.x, rate, steps, rhythm, yaw, pitch, fastest))
        }
    }

    /// Strength (g) and speed of the step rhythm, 1.4 to 2.4 a second, and the whole shake of the accelerometer.
    static func steps(_ m: SonyMotion) -> (steps: Double, rhythm: Double, rate: Double) {
        let f = m.frames
        let accel = f.map { f -> Double in f.accel.isEmpty ? 0 : f.accel.map { Double(($0 * $0).sum().squareRoot()) }.reduce(0, +) / Double(f.accel.count) }
        let mean = accel.reduce(0, +) / Double(accel.count)
        var steps = 0.0, rhythm = 0.0
        for hz in stride(from: 1.4, through: 2.4, by: 0.1) {
            var c = 0.0, s = 0.0
            for (i, a) in accel.enumerated() { let p = 2 * .pi * hz * f[i].time; c += (a - mean) * cos(p); s += (a - mean) * sin(p) }
            let v = 2 * (c * c + s * s).squareRoot() / Double(accel.count)
            if v > steps { steps = v; rhythm = hz }
        }
        return (steps, rhythm, (accel.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(accel.count)).squareRoot())
    }
}

extension SonyMotion.Frame {
    /// The gyro of the whole frame on average.
    var turning: SIMD3<Double> { gyro.isEmpty ? SIMD3() : gyro.map { SIMD3<Double>($0) }.reduce(SIMD3(), +) / Double(gyro.count) }
}
