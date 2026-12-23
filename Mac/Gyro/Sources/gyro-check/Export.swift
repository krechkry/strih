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

    static func mode(_ f: SonyMotion.Frame) -> String {
        if f.stabilizerFlag == 1 { return "off" }
        return f.sensor.x / f.cropSize.x > 1.05 ? "active" : "standard"
    }

    static func round(_ v: Double, _ d: Double) -> Double { (v * d).rounded() / d }

    static func clip(_ m: SonyMotion, _ o: CameraPath.Options) -> Clip {
        let path = CameraPath(m, o), first = m.frames[0]
        let rows = [0.0, Double(m.height - 1) / 2, Double(m.height - 1)]
        let silent = m.frames.contains(where: \.lensShiftMissing)
        let items = m.frames.indices.map { n -> Item in
            let f = m.frames[n], px = m.scale(f) / f.pitch
            let times = rows.map { path.time(frame: n, row: $0) }
            let sensor = times.map { path.sensor($0) }
            let h = n + 1 < m.frames.count ? path.homography(from: n, to: n + 1) : nil
            return Item(i: n, t: round(f.time, 1e6), same: n > 0 && times[1] - path.time(frame: n - 1, row: rows[1]) < 0.5 / m.fps ? true : nil,
                        focalPx: round(path.focal(n) * px.x, 100),
                        time: times.map { round($0, 1e6) },
                        q: times.map { let q = path.orientation($0).vector; return [q.x, q.y, q.z, q.w].map { round($0, 1e9) } },
                        sensorPx: sensor.map { [round($0.shift.x * px.x, 1000), round($0.shift.y * px.y, 1000)] },
                        sensorRollDeg: sensor.map { round($0.roll * 180 / .pi, 1e5) },
                        next: h.map { h in (0..<3).flatMap { r in (0..<3).map { c in round(h[c][r], 1e10) } } })
        }
        return Clip(file: m.file, camera: m.model ?? "", fps: m.fps, width: m.width, height: m.height, frameCount: m.frames.count,
                    stabilization: mode(first), sensorCrop: round(first.sensor.x / first.cropSize.x, 1000), sensorMotionRecorded: !first.sensorShift.isEmpty,
                    lensMotion: silent ? "stabilizes, not recorded" : first.lensShift.isEmpty ? "none" : "recorded",
                    usableAsPictureTruth: !silent, doubledFrames: items.contains { $0.same == true },
                    focalWrittenMM: first.focal, focalSource: first.focal == nil ? "measured from the picture, the lens does not talk to the camera" : "camera, corrected for its own distortion compensation",
                    readoutSeconds: first.readout * first.cropSize.y / first.sensor.y, exposureSeconds: first.exposure,
                    gyroZeroDegPerSec: [o.bias.x, o.bias.y, o.bias.z].map { round($0 * 180 / .pi, 1000) }, frames: items)
    }
}
