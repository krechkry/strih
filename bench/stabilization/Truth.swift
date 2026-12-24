import Foundation

/// How the camera really moved, from its gyro and sensor (one JSON a clip, made by the gyro reader). Pixels of the
/// 3840 x 2160 picture, y down there; picture heights from the middle, y up here.
final class Truth {
    struct File: Decodable {
        struct Frame: Decodable {
            var t: Double
            var time: [Double]
            var q: [[Double]]
            var sensorPx: [[Double]]
            var sensorRollDeg: [Double]
            var focalPx: Double
            var next: [Double]?
            var same: Bool?
        }
        var fps: Double, width: Double, height: Double, readoutSeconds: Double
        var stabilization: String
        var usableAsPictureTruth: Bool
        var frames: [Frame]
    }
    let f: File
    let start: Int        // the file's frame for frame 0 of the clip

    init?(_ url: URL, from: Double) {
        guard let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d) else { return nil }
        self.f = f
        start = f.frames.firstIndex { $0.t >= from - 1e-3 } ?? 0
    }

    private func mix(_ a: [Double], _ v: Double) -> Double {
        // first, middle, last line
        let k = min(max(v / (f.height - 1), 0), 1) * 2
        return k <= 1 ? a[0] + (a[1] - a[0]) * k : a[1] + (a[2] - a[1]) * (k - 1)
    }

    private func parts(_ i: Int, _ v: Double) -> (q: [Double], sx: Double, sy: Double, r: Double, focal: Double) {
        let x = f.frames[min(max(i + start, 0), f.frames.count - 1)]
        var q = (0..<4).map { k in mix(x.q.map { $0[k] }, v) }
        let n = (q.reduce(0) { $0 + $1 * $1 }).squareRoot()
        for k in 0..<4 { q[k] /= n }
        return (q, mix(x.sensorPx.map { $0[0] }, v), mix(x.sensorPx.map { $0[1] }, v), mix(x.sensorRollDeg, v) * .pi / 180, x.focalPx)
    }

    private func turn(_ q: [Double], _ v: (Double, Double, Double), back: Bool = false) -> (Double, Double, Double) {
        let s = back ? -1.0 : 1.0, x = q[0] * s, y = q[1] * s, z = q[2] * s, w = q[3]
        let tx = 2 * (y * v.2 - z * v.1), ty = 2 * (z * v.0 - x * v.2), tz = 2 * (x * v.1 - y * v.0)
        return (v.0 + w * tx + y * tz - z * ty, v.1 + w * ty + z * tx - x * tz, v.2 + w * tz + x * ty - y * tx)
    }

    /// Where a point of frame i - 1's footage is in frame i's, its lines included.
    func follow(_ i: Int, _ p: (x: Double, y: Double)) -> (x: Double, y: Double) {
        let H = f.height, W = f.width
        // on the picture: pixel u, v (0: middle of the first one)
        let v = H / 2 - p.y * H - 0.5, ax = p.x * H, ay = -p.y * H
        let a = parts(i - 1, v)
        let px = cos(a.r) * ax - sin(a.r) * ay + a.sx, py = sin(a.r) * ax + cos(a.r) * ay + a.sy
        let dir = turn(a.q, (px, py, a.focal))
        var u = v
        var out = (x: 0.0, y: 0.0)
        for _ in 0..<4 {
            let b = parts(i, u)
            let d = turn(b.q, dir, back: true)
            let k = b.focal / max(d.2, 1e-6)
            let sx = d.0 * k - b.sx, sy = d.1 * k - b.sy
            let bx = cos(b.r) * sx + sin(b.r) * sy, by = -sin(b.r) * sx + cos(b.r) * sy
            u = by + H / 2 - 0.5
            out = (bx / H, -by / H)
        }
        _ = W
        return out
    }

    /// The move of the middle line from frame i - 1 to i.
    func step(_ i: Int) -> Mat3? {
        let k = i - 1 + start
        guard k >= 0, k < f.frames.count, let n = f.frames[k].next, n.count == 9 else { return nil }
        let H = f.height, W = f.width
        // pixels <- picture heights
        let P = Mat3(a: H, b: 0, c: W / 2 - 0.5, d: 0, e: -H, f: H / 2 - 0.5)
        return P.inverse.times(Mat3(a: n[0], b: n[1], c: n[2], d: n[3], e: n[4], f: n[5], g: n[6], h: n[7], i: n[8])).times(P).normalized
    }

    func same(_ i: Int) -> Bool { let k = i + start; return k < f.frames.count && f.frames[k].same == true }
}

extension Truth {
    /// A made-up scene seen by a camera that moves like the real one did (its body only, without the sensor).
    func shot(_ name: String, exposure: Double) -> SynthShot {
        let fr = f.frames
        let ang = fr.map { x -> (Double, Double, Double) in
            let q = x.q[1]
            let z = turn(q, (0, 0, 1)), r = turn(q, (1, 0, 0))
            return (atan2(z.0, z.2), -asin(max(-1, min(1, z.1))), -atan2(r.1, r.0))
        }
        // the camera's own way between frames: a smooth curve through them (their readings are lines apart)
        let t0 = fr[start].time[1], times = fr.map { $0.time[1] - t0 }
        func at(_ t: Double) -> (Double, Double, Double) {
            var i = max(0, min(times.count - 2, Int((t + times[start] - times[0]) * f.fps)))
            while i > 0 && times[i] > t { i -= 1 }
            while i < times.count - 2 && times[i + 1] <= t { i += 1 }
            let k = min(max((t - times[i]) / (times[i + 1] - times[i]), 0), 1)
            let a = ang[max(i - 1, 0)], b = ang[i], c = ang[i + 1], d = ang[min(i + 2, ang.count - 1)]
            func cr(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                b + 0.5 * k * (c - a + k * (2 * a - 5 * b + 4 * c - d + k * (3 * (b - c) + d - a)))
            }
            return (cr(a.0, b.0, c.0, d.0), cr(a.1, b.1, c.1, d.1), cr(a.2, b.2, c.2, d.2))
        }
        return SynthShot(name: name, seconds: Double(fr.count - start) / f.fps, fps: f.fps, camera: { t in let a = at(t); return (a.0, a.1, a.2, 0) },
                         focal: fr[start].focalPx / f.height, readout: f.readoutSeconds, shutter: exposure)
    }
}
