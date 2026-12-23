import Foundation
import simd
import SonyMotion

/// The recorded movement as JSON, for checking an engine that measures movement from the picture.
/// The axes and units are described in the README written next to the files.
enum Export {
    struct Clip: Encodable {
        var file: String, camera: String, fps: Double, width: Int, height: Int, frameCount: Int
        var stabilization: String, sensorCrop: Double, sensorMotionRecorded: Bool, lensMotion: String
        /// The picture really moved the way this file says. False when the lens stabilized and kept it to itself.
        var usableAsPictureTruth: Bool
        var doubledFrames: Bool
        /// Active: the camera redraws the frame, `q` is where the finished picture looks, not the body of the camera.
        var redrawnByCamera: Bool
        var focalWrittenMM: Double?, focalSource: String
        var readoutSeconds: Double, exposureSeconds: Double
        var gyroZeroDegPerSec: [Double]
        var frames: [Item]
    }
    struct Item: Encodable {
        var i: Int, t: Double, same: Bool?
        var focalPx: Double
        /// first row, middle row, last row
        var time: [Double], q: [[Double]], sensorPx: [[Double]], sensorRollDeg: [Double]
        var next: [Double]?
    }

    /// The formula of the README next to the files, for checking that it says the same as the program. Largest miss in pixels.
    static func miss(_ clip: Clip, _ path: CameraPath) -> Double {
        var worst = 0.0
        let size = SIMD2(Double(clip.width), Double(clip.height))
        for n in stride(from: 0, to: clip.frames.count, by: 7) {
            let f = clip.frames[n]
            for (k, v) in [0.0, size.y / 2 - 0.5, size.y - 1].enumerated() {
                for u in [0.0, size.x / 2, size.x - 1] {
                    let a = SIMD2(u, v) + 0.5 - size / 2, r = f.sensorRollDeg[k] * .pi / 180
                    let p = SIMD2(cos(r) * a.x - sin(r) * a.y + f.sensorPx[k][0], sin(r) * a.x + cos(r) * a.y + f.sensorPx[k][1])
                    let q = simd_quatd(ix: f.q[k][0], iy: f.q[k][1], iz: f.q[k][2], r: f.q[k][3])
                    let back = path.toPixel(frame: n, row: v) * q.act(SIMD3(p.x, p.y, f.focalPx))
                    worst = max(worst, simd_distance(SIMD2(back.x, back.y) / back.z, SIMD2(u, v)))
                }
            }
        }
        return worst
    }

    static func round(_ v: Double, _ d: Double) -> Double { (v * d).rounded() / d }

    static func clip(_ m: SonyMotion, _ o: CameraPath.Options) -> Clip {
        let path = CameraPath(m, o), first = m.frames[0]
        let rows = [0.0, Double(m.height - 1) / 2, Double(m.height - 1)]
        let silent = m.frames.contains(where: \.lensShiftMissing)
        let items = m.frames.indices.map { n -> Item in
            let f = m.frames[n], px = m.scale(f) / f.pitch
            let times = rows.map { path.time(frame: n, row: $0) }
            // In Active the camera drew the shift of the sensor into the frame as a turn, so it belongs to the turn here too.
            let drawn = path.drawnTurn(frame: n)
            let sensor = times.map { t in let s = path.sensor(t); return (shift: s.shift - (drawn?.shift ?? SIMD2()), roll: s.roll) }
            let h = n + 1 < m.frames.count ? path.homography(from: n, to: n + 1) : nil
            return Item(i: n, t: round(f.time, 1e6), same: n > 0 && times[1] - path.time(frame: n - 1, row: rows[1]) < 0.5 / m.fps ? true : nil,
                        focalPx: round(path.focal(n) * px.x, 100),
                        time: times.map { round($0, 1e6) },
                        q: times.map { let q = (path.orientation($0) * (drawn?.turn ?? simd_quatd(ix: 0, iy: 0, iz: 0, r: 1))).vector; return [q.x, q.y, q.z, q.w].map { round($0, 1e9) } },
                        sensorPx: sensor.map { [round($0.shift.x * px.x, 1000), round($0.shift.y * px.y, 1000)] },
                        sensorRollDeg: sensor.map { round($0.roll * 180 / .pi, 1e5) },
                        next: h.map { h in (0..<3).flatMap { r in (0..<3).map { c in round(h[c][r], 1e10) } } })
        }
        return Clip(file: m.file, camera: m.model ?? "", fps: m.fps, width: m.width, height: m.height, frameCount: m.frames.count,
                    stabilization: m.steadyShot.rawValue, sensorCrop: round(first.sensor.x / first.cropSize.x, 1000), sensorMotionRecorded: !first.sensorShift.isEmpty,
                    lensMotion: silent ? "stabilizes, not recorded" : first.lensShift.isEmpty ? "none" : "recorded",
                    usableAsPictureTruth: !silent, doubledFrames: items.contains { $0.same == true },
                    redrawnByCamera: path.drawnTurn(frame: 0) != nil,
                    focalWrittenMM: first.focal, focalSource: first.focal == nil ? "measured from the picture, the lens does not talk to the camera" : "camera, corrected for its own distortion compensation",
                    readoutSeconds: first.readout * first.cropSize.y / first.sensor.y, exposureSeconds: first.exposure,
                    gyroZeroDegPerSec: [o.bias.x, o.bias.y, o.bias.z].map { round($0 * 180 / .pi, 1000) }, frames: items)
    }
}
