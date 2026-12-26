import Foundation
import simd

/// Which way the camera looked at any moment, and where a pixel of a frame really pointed.
///
/// Axes everywhere: x to the right of the picture, y down, z away from the camera. Pixels of the finished picture,
/// the middle of the first one is 0. All of it was checked against the picture itself on FX30 footage (see README):
/// the gyro turns by (-x, -y, z), a sensor shifted by +x moves the picture by -x.
public struct CameraPath: Sendable {
    public struct Options: Sendable {
        /// Use the recorded shift of the sensor (IBIS).
        public var sensorShift = true
        /// Use the recorded roll of the sensor.
        public var sensorRoll = true
        /// In Active the camera also redraws the whole frame so that a shifted sensor looks like a camera that turned, corners
        /// included. The file does not say so (measured on FX30 with a 9 mm lens). Nil = by the mode of the clip.
        public var shiftLooksLikeTurn: Bool?
        /// Use the recorded movement of the lens element (OSS), when the lens writes it.
        public var lensShift = true
        /// Use the table of the lens, which belongs to a picture that the camera did not straighten. Nil = as the file says.
        public var lensTable: Bool?
        /// The camera straightened the picture itself (distortion compensation), which also enlarges it.
        public var straightened = true
        /// Millimetres, for a lens that does not talk to the camera, or to put its number right.
        public var focal: Double?
        public var focalScale = 1.0
        /// Bending of the picture by a lens without a table: how much further from the middle the corner of the sensor
        /// would be with a perfectly straight lens. 0.02 = 2 % further (barrel), negative = pincushion.
        public var bend = 0.0
        /// The same with higher powers of the distance, for a lens described by somebody else.
        public var bendMore = SIMD2<Double>()
        /// What the gyro reads when the camera does not turn (its own axes, radians per second). The file does not say it.
        public var bias = SIMD3<Double>()
        /// Seconds added to the clock of the picture. The camera's own "exposure offset" (0.746 ms on FX30), and the picture agrees.
        public var delay = 0.000746
        public var readoutScale = 1.0
        public init() {}
    }

    public let motion: SonyMotion
    public var options: Options
    private var step: Double
    /// Which way the camera looked, every `step`. Floats: an hour has millions of them, and what is lost on the longest lens
    /// is two thousandths of a pixel.
    private var turns: [SIMD4<Float>] = []
    private func turn(_ i: Int) -> simd_quatd { simd_quatd(vector: SIMD4<Double>(turns[i])) }
    private let moved: Moved

    /// What the sensor and the lens did, on one clock. The same for every way of reading the gyro.
    private final class Moved: Sendable {
        struct Row: Sendable {
            var times: [Double] = [], values: [SIMD4<Float>] = []
            mutating func add(_ r: [SonyMotion.Reading], _ start: Double) {
                for x in r { times.append(start + x.time); values.append(SIMD4<Float>(SIMD4(x.value, 0))) }
            }
        }
        let shift: Row, roll: Row, lens: Row
        init(_ motion: SonyMotion) {
            var shift = Row(), roll = Row(), lens = Row()
            for f in motion.frames { shift.add(f.sensorShift, f.time); roll.add(f.sensorRoll, f.time); lens.add(f.lensShift, f.time) }
            (self.shift, self.roll, self.lens) = (shift, roll, lens)
        }
    }

    public init(_ motion: SonyMotion, _ options: Options = Options()) { self.init(motion, options, moved: Moved(motion)) }

    /// The same shot with another zero of the gyro, another lens and so on.
    public func with(_ options: Options) -> CameraPath { CameraPath(motion, options, moved: moved) }

    private init(_ motion: SonyMotion, _ options: Options, moved: Moved) {
        self.motion = motion
        self.options = options
        self.moved = moved
        step = 1 / 1000
        // The readings one after another, without a copy of all of them. Every packet says when its first one was taken, so a
        // lost reading cannot make the clocks drift.
        let frames = motion.frames, zero = options.bias
        var f = 0, i = 0
        func next() -> (time: Double, rate: SIMD3<Double>)? {
            while f < frames.count, i >= frames[f].gyro.count { f += 1; i = 0 }
            guard f < frames.count else { return nil }
            let g = SIMD3<Double>(frames[f].gyro[i]) - zero, t = frames[f].time + frames[f].gyroOffset + Double(i) / max(frames[f].gyroRate, 1)
            i += 1
            return (t, SIMD3(-g.x, -g.y, g.z))
        }
        let last = frames.last { !$0.gyro.isEmpty }, end = last.map { $0.time + $0.gyroOffset + Double($0.gyro.count - 1) / max($0.gyroRate, 1) } ?? 0
        var a = next(), b = next() ?? a, after = next()
        start = a?.time ?? 0
        var q = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        turns.reserveCapacity(max(1, Int(max(0, end - start) / step) + 2))
        turns.append(SIMD4<Float>(q.vector))
        var t = start
        while t < end, let from = a, let to = b {
            // middle of the step, straight line between neighbouring readings
            let middle = t + step / 2
            if after != nil, to.time < middle { (a, b, after) = (b, after, next()); continue }
            let part = min(1, max(0, (middle - from.time) / max(to.time - from.time, 1e-9)))
            let w = from.rate + (to.rate - from.rate) * part
            let angle = simd_length(w) * step
            if angle > 1e-12 { q = (q * simd_quatd(angle: angle, axis: simd_normalize(w))).normalized }
            turns.append(SIMD4<Float>(q.vector))
            t += step
        }
    }

    private var start: Double

    /// The same path with the turning worked out by somebody else (camera to room, our axes, seconds of the video).
    public func turning(_ q: [simd_quatd], at times: [Double]) -> CameraPath {
        var out = self
        guard let first = times.first, let last = times.last, times.count == q.count, times.count > 1 else { return self }
        out.start = first; out.turns = []
        var k = 0, t = first
        while t <= last {
            while k + 2 < times.count, times[k + 1] < t { k += 1 }
            let part = min(1, max(0, (t - times[k]) / max(times[k + 1] - times[k], 1e-9)))
            out.turns.append(SIMD4<Float>(simd_slerp(q[k], q[k + 1], part).vector))
            t += step
        }
        return out
    }

    /// Turns a direction seen by the camera at `time` into a direction in the room.
    public func orientation(_ time: Double) -> simd_quatd {
        let at = (time - start) / step
        guard at > 0 else { return turn(0) }
        let i = Int(at)
        guard i + 1 < turns.count else { return turn(turns.count - 1) }
        return simd_slerp(turn(i), turn(i + 1), at - Double(i))
    }

    /// The middle of the exposure of a row. The camera writes the end of the exposure of the first row of the sensor.
    public func time(frame n: Int, row: Double) -> Double {
        let f = motion.frames[n]
        let sensorRow = f.cropOrigin.y + (row + 0.5) / Double(motion.height) * f.cropSize.y
        return f.time + f.start - f.exposure / 2 + f.readout * options.readoutScale * sensorRow / f.sensor.y + options.delay
    }

    public func focal(_ n: Int) -> Double {
        let f = motion.frames[n]
        if let known = options.focal { return known * options.focalScale }
        return (f.focal ?? 0) * options.focalScale * (options.straightened && !usesTable(f) ? CameraPath.straightening(f) : 1)
    }

    private func usesTable(_ f: SonyMotion.Frame) -> Bool { f.lens != nil && (options.lensTable ?? (f.straightened == false)) }

    /// The focal length for drawing with a matrix. It cannot bend, so a picture with the bending of the lens gets the one that fits it best as a whole.
    private func flatFocal(_ n: Int) -> Double {
        let f = motion.frames[n]
        return focal(n) * (options.straightened && options.focal == nil && usesTable(f) ? CameraPath.straightening(f) : 1)
    }

    /// A camera that straightens the picture of a pincushion lens has to enlarge it to fill the corners, so the finished
    /// picture belongs to a longer lens than the written one. The table of the lens says by how much (FX30 with
    /// the 18-105 G: 1.09, measured on the picture 1.09 to 1.11).
    public static func straightening(_ f: SonyMotion.Frame) -> Double {
        guard let lens = f.lens, let mm = f.focal, mm > 0 else { return 1 }
        let corner = simd_length(f.sensor * f.pitch / 2)
        return corner / tan(angle(lens, corner)) / mm
    }

    /// Pixels of one frame to pixels of another for things standing still far away, taken at the middle row of both.
    /// Row by row differences (rolling shutter) are not in it.
    public func homography(from a: Int, to b: Int) -> simd_double3x3 {
        let row = Double(motion.height - 1) / 2
        let h = toPixel(frame: b, row: row) * toPixel(frame: a, row: row).inverse
        return h * (1 / h[2][2])
    }

    /// Direction in the room to a pixel of the finished picture, for the moment when one row was exposed. For drawing.
    /// A bending of the lens (`bend`, `lensTable`) is not in it, a matrix cannot do that.
    public func toPixel(frame n: Int, row: Double) -> simd_double3x3 {
        let f = motion.frames[n], k = f.pitch / motion.scale(f), t = time(frame: n, row: row)
        let half = SIMD2(Double(motion.width), Double(motion.height)) / 2 - 0.5
        let (shift, roll) = sensor(t), c = cos(roll), s = sin(roll)
        let mm = simd_double3x3(rows: [SIMD3(k.x, 0, -half.x * k.x), SIMD3(0, k.y, -half.y * k.y), SIMD3(0, 0, 1)])
        let rolled = simd_double3x3(rows: [SIMD3(c, -s, 0), SIMD3(s, c, 0), SIMD3(0, 0, 1)])
        return (simd_double3x3(orientation(t)) * throughLens(shift, frame: n, focal: flatFocal(n)) * rolled * mm).inverse
    }

    /// The turn the camera drew into the frame in Active, one for the whole frame, by where the sensor was at its first row.
    public func drawnTurn(frame n: Int) -> (turn: simd_quatd, shift: SIMD2<Double>)? {
        guard looksLikeTurn else { return nil }
        let shift = sensor(time(frame: n, row: 0)).shift
        return (simd_quatd(from: SIMD3(0, 0, 1), to: simd_normalize(SIMD3(shift.x, shift.y, focal(n)))), shift)
    }

    /// A place on the sensor (millimetres from its own middle, 1) to a direction in the camera's axes, with the sensor shifted.
    private func throughLens(_ shift: SIMD2<Double>, frame n: Int, focal f: Double) -> simd_double3x3 {
        let straight = simd_double3x3(diagonal: SIMD3(1, 1, f))
        func moved(_ d: SIMD2<Double>) -> simd_double3x3 { simd_double3x3(rows: [SIMD3(1, 0, d.x / f), SIMD3(0, 1, d.y / f), SIMD3(0, 0, 1)]) }
        guard let drawn = drawnTurn(frame: n) else { return moved(shift) * straight }
        // what the sensor did since the first row is still a shift
        return moved(shift - drawn.shift) * simd_double3x3(drawn.turn) * straight
    }

    private var bends: Bool { options.bend != 0 || options.bendMore != SIMD2() }
    private func bent(_ far: Double) -> Double { let q = far * far; return 1 + q * (options.bend + q * (options.bendMore.x + q * options.bendMore.y)) }

    private var looksLikeTurn: Bool { options.shiftLooksLikeTurn ?? (motion.steadyShot == .active) }

    private static func read(_ row: Moved.Row, _ at: Double) -> SIMD4<Double> {
        let times = row.times, values = row.values
        guard let first = times.first, let last = times.last else { return SIMD4() }
        if at <= first { return SIMD4<Double>(values[0]) }
        if at >= last { return SIMD4<Double>(values[values.count - 1]) }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if times[mid] <= at { lo = mid } else { hi = mid } }
        let a = SIMD4<Double>(values[lo]), b = SIMD4<Double>(values[hi])
        return a + (b - a) * ((at - times[lo]) / max(times[hi] - times[lo], 1e-9))
    }

    /// Shift (millimetres) and roll (radians) of the sensor against the lens at a moment.
    public func sensor(_ time: Double) -> (shift: SIMD2<Double>, roll: Double) {
        var shift = SIMD2<Double>(), roll = 0.0
        if options.sensorShift { let s = CameraPath.read(moved.shift, time); shift = SIMD2(s.x, s.y) }
        if options.lensShift, !moved.lens.times.isEmpty { let s = CameraPath.read(moved.lens, time); shift -= SIMD2(s.x, s.y) }
        if options.sensorRoll { roll = CameraPath.read(moved.roll, time).z }
        return (shift, roll)
    }

    /// Direction in the camera's own axes that a pixel looked at.
    public func ray(_ pixel: SIMD2<Double>, frame n: Int) -> SIMD3<Double> {
        let f = motion.frames[n]
        let half = SIMD2(Double(motion.width), Double(motion.height)) / 2
        let s = (pixel + 0.5 - half) / motion.scale(f) * f.pitch
        let (shift, roll) = sensor(time(frame: n, row: pixel.y))
        let c = cos(roll), k = sin(roll)
        let v = throughLens(shift, frame: n, focal: focal(n)) * SIMD3(c * s.x - k * s.y, k * s.x + c * s.y, 1)
        var p = SIMD2(v.x, v.y) / v.z * focal(n)
        let r = simd_length(p)
        if bends { p *= bent(r / simd_length(f.sensor * f.pitch / 2)) }
        if usesTable(f), let lens = f.lens, r > 1e-9 {
            let angle = CameraPath.angle(lens, r) / options.focalScale
            return SIMD3(p.x / r * sin(angle), p.y / r * sin(angle), cos(angle))
        }
        return simd_normalize(SIMD3(p.x, p.y, focal(n)))
    }

    /// The pixel of a frame that looks in a direction (camera axes), when the row is known well enough.
    public func pixel(_ ray: SIMD3<Double>, frame n: Int, row: Double) -> SIMD2<Double>? {
        guard ray.z > 1e-6 else { return nil }
        let f = motion.frames[n]
        let half = SIMD2(Double(motion.width), Double(motion.height)) / 2
        var p = SIMD2(ray.x, ray.y) / ray.z * focal(n)
        if usesTable(f), let lens = f.lens {
            let across = simd_length(SIMD2(ray.x, ray.y))
            if across > 1e-12 { p = SIMD2(ray.x, ray.y) / across * CameraPath.reach(lens, atan2(across, ray.z) * options.focalScale) }
        }
        if bends {
            let corner = simd_length(f.sensor * f.pitch / 2), straight = p
            for _ in 0..<6 { p = straight / bent(simd_length(p) / corner) }
        }
        let (shift, roll) = sensor(time(frame: n, row: row))
        let c = cos(roll), k = sin(roll)
        let v = throughLens(shift, frame: n, focal: focal(n)).inverse * SIMD3(p.x, p.y, focal(n)), q = SIMD2(v.x, v.y) / v.z
        let s = SIMD2(c * q.x + k * q.y, -k * q.x + c * q.y)
        return s / f.pitch * motion.scale(f) + half - 0.5
    }

    /// Where a still thing seen at `pixel` in one frame should be in another one, if the camera only turned.
    public func follow(_ pixel: SIMD2<Double>, from a: Int, to b: Int, row: Double) -> SIMD2<Double>? {
        let world = orientation(time(frame: a, row: pixel.y)).act(ray(pixel, frame: a))
        return self.pixel(orientation(time(frame: b, row: row)).inverse.act(world), frame: b, row: row)
    }

    /// Angle from the axis (radians) for a distance from the middle of the sensor (millimetres), by the table of the lens.
    public static func angle(_ lens: SonyMotion.Lens, _ r: Double) -> Double {
        let at = r / lens.reach * Double(lens.angles.count)
        let i = min(Int(at), lens.angles.count - 1)
        let a = i == 0 ? 0 : lens.angles[i - 1], b = lens.angles[i]
        return a + (b - a) * (at - Double(i))
    }

    static func reach(_ lens: SonyMotion.Lens, _ angle: Double) -> Double {
        var i = 0
        while i + 1 < lens.angles.count, lens.angles[i] < angle { i += 1 }
        let a = i == 0 ? 0 : lens.angles[i - 1], b = lens.angles[i]
        return (Double(i) + (angle - a) / max(b - a, 1e-9)) * lens.reach / Double(lens.angles.count)
    }
}
