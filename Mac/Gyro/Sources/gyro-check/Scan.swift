import Foundation
import SonyMotion

/// One line for every clip: what it is, how much the camera, the sensor and the lens moved.
enum Scan {
    static func run(_ files: [URL]) {
        print("file,w,h,fps,sec,created,capture,lens,gamma,focal0,focal1,crop,cropMoves,sensorW,exposure_ms,readout_ms,start_ms,gyroOff_ms,gyroHz,axes,flag,ibisN,ibisX_mm,ibisY_mm,ibisRms_um,roll_deg,ossN,ossX,ossY,shake_dps,slow_dps,lensRows,ossMissing,doubled")
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            let line: String
            do { line = try one(files[i]) } catch { line = "\(files[i].lastPathComponent),\(error)" }
            lock.lock(); print(line); fflush(stdout); lock.unlock()
        }
    }

    static func one(_ url: URL) throws -> String {
        let m = try SonyMotion(url: url)
        let f = m.frames
        let first = f[0]
        func range(_ v: [Double]) -> Double { (v.max() ?? 0) - (v.min() ?? 0) }
        let sx = f.flatMap { $0.sensorShift.map(\.value.x) }, sy = f.flatMap { $0.sensorShift.map(\.value.y) }
        let roll = f.flatMap { $0.sensorRoll.map(\.value.z) }
        let ox = f.flatMap { $0.lensShift.map(\.value.x) }, oy = f.flatMap { $0.lensShift.map(\.value.y) }
        func rms(_ v: [Double]) -> Double {
            guard !v.isEmpty else { return 0 }
            let mean = v.reduce(0, +) / Double(v.count)
            return (v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(v.count)).squareRoot()
        }
        // slow = half a second average of the turning, shake = the rest
        let means = f.map { $0.gyro.isEmpty ? SIMD3<Double>() : $0.gyro.reduce(SIMD3(), +) / Double($0.gyro.count) }
        let half = max(1, Int(m.fps / 4))
        var slow = 0.0, shake = 0.0
        for i in means.indices {
            let window = means[max(0, i - half)...min(means.count - 1, i + half)]
            let s = window.reduce(SIMD3(), +) / Double(window.count)
            slow += (s * s).sum(); let d = means[i] - s; shake += (d * d).sum()
        }
        let n = Double(means.count), deg = 180 / Double.pi
        let crops = Set(f.map { "\($0.cropOrigin) \($0.cropSize)" }).count
        let s = { (v: Double, d: Int) in String(format: "%.\(d)f", v) }
        return [m.file, "\(m.width)", "\(m.height)", s(m.fps, 2), s(m.duration, 1), m.created ?? "", m.captureFPS ?? "", m.lensName ?? "", m.gamma ?? "",
                s(first.focal ?? 0, 1), s(f.last!.focal ?? 0, 1), s(first.sensor.x / first.cropSize.x, 3), "\(crops)", s(first.sensor.x, 0),
                s(first.exposure * 1000, 2), s(first.readout * 1000, 2), s(first.start * 1000, 3), s(first.gyroOffset * 1000, 3),
                s(first.gyroRate, 0), m.orientation, "\(Set(f.compactMap(\.stabilizerFlag)).sorted())".replacingOccurrences(of: ",", with: "/"),
                "\(first.sensorShift.count)", s(range(sx), 3), s(range(sy), 3), s((rms(sx) * rms(sx) + rms(sy) * rms(sy)).squareRoot() * 1000, 1),
                s(range(roll) * deg, 2), "\(first.lensShift.count)", s(range(ox), 3), s(range(oy), 3),
                s((shake / n).squareRoot() * deg, 2), s((slow / n).squareRoot() * deg, 2), "\(first.lens?.angles.count ?? 0)", "\(f.filter(\.lensShiftMissing).count * 100 / f.count)",
                // slower shutter than the frame rate: the camera writes the same exposure twice
                "\(f.filter { $0.start < $0.exposure / 4 }.count * 100 / f.count)"].joined(separator: ",")
    }
}
