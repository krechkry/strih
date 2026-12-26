import Foundation

/// Everything a Sony camera wrote down about its own movement, frame by frame.
/// Units: seconds, radians per second, g, millimetres, sensor pixels. Axes are the camera's own (see `CameraPath`).
public struct SonyMotion: Sendable {
    /// Sixteen bytes, a long shot has hundreds of thousands of them.
    public struct Reading: Sendable {
        private var packed: SIMD4<Float>
        /// Seconds, on the clock described at `Frame.start`.
        public var time: Double { Double(packed.w) }
        public var value: SIMD3<Double> { SIMD3(Double(packed.x), Double(packed.y), Double(packed.z)) }
        public init(time: Double, value: SIMD3<Double>) { packed = SIMD4(Float(value.x), Float(value.y), Float(value.z), Float(time)) }
    }

    /// How the picture at a distance from the middle of the sensor relates to the angle it came from.
    public struct Lens: Equatable, Sendable {
        /// Millimetres from the middle for the last row of the table. The rows are evenly spaced, zero is left out.
        public var reach: Double
        /// Radians, one for each row.
        public var angles: [Double]
    }

    public struct Frame: Sendable {
        /// Where the frame sits in the video, seconds from the first frame.
        public var time: Double
        /// The camera's own offset of the frame, exposure and time to read the whole sensor crop, seconds.
        public var start: Double
        public var exposure: Double
        public var readout: Double
        /// Millimetres. Comes from the lens, changes when zooming. Missing with a lens that does not talk to the camera.
        public var focal: Double?
        public var sensor: SIMD2<Double>
        /// Millimetres of one sensor pixel.
        public var pitch: SIMD2<Double>
        /// The part of the sensor the picture was made from, sensor pixels.
        public var cropOrigin: SIMD2<Double>
        public var cropSize: SIMD2<Double>
        public var lens: Lens?
        /// The camera took the bending of the lens out of the picture itself (distortion compensation). Nil = the file does not say.
        public var straightened: Bool?
        /// Movement of the sensor (IBIS): x, y in millimetres, z is roll in radians. Times as written, from the frame's own zero.
        public var sensorShift: [Reading]
        public var sensorRoll: [Reading]
        /// Movement of the stabilizing lens element (OSS), as written, millimetres.
        public var lensShift: [Reading]
        /// The lens stabilizes by itself and did not write down how: the table says 0xFFFFFFFF rows instead of zero.
        public var lensShiftMissing: Bool
        public var gyro: [SIMD3<Float>]
        /// Only when it was asked for, nothing in the app needs it.
        public var accel: [SIMD3<Float>]
        public var gyroRate: Double
        public var accelRate: Double
        public var gyroOffset: Double
        public var accelOffset: Double
        /// As written. On FX30 it is 1 when the stabilization is off (seen on one clip only), 0 in Standard and Active.
        public var stabilizerFlag: Int?
        public var iso: Int?
    }

    public var file: String
    public var width: Int
    public var height: Int
    public var fps: Double
    public var model: String?
    public var lensName: String?
    public var captureFPS: String?
    public var gamma: String?
    public var created: String?
    public var orientation: String
    public var frames: [Frame]

    public var duration: Double { Double(frames.count) / max(fps, 1) }
    /// Magnification from the sensor to the picture.
    public func scale(_ frame: Frame) -> SIMD2<Double> {
        SIMD2(Double(width), Double(height)) / frame.cropSize
    }
    /// Focal length in pixels of the finished picture.
    public func focalPixels(_ frame: Frame, focal: Double) -> SIMD2<Double> {
        SIMD2(repeating: focal) / frame.pitch * scale(frame)
    }

    public enum SteadyShot: String, Sendable { case off, standard, active, unknown }

    /// The menu setting, as far as the file gives it away. Active takes a slightly smaller part of the sensor (1.12x on FX30).
    /// Other crops exist for other reasons (fast frame rates, zoom in the camera), so those say "unknown".
    public var steadyShot: SteadyShot {
        guard let f = frames.first, let flag = f.stabilizerFlag else { return .unknown }
        if flag == 1 { return .off }
        let crop = f.sensor.x / f.cropSize.x
        if crop < 1.02 { return .standard }
        return crop > 1.08 && crop < 1.17 ? .active : .unknown
    }

    public enum Problem: Error, CustomStringConvertible {
        case noMotion
        public var description: String { "the file has no movement data from a Sony camera" }
    }

    /// Movement put together by hand, for tests and for other cameras one day.
    init(width: Int, height: Int, fps: Double, frames: [Frame]) {
        file = ""
        self.width = width
        self.height = height
        self.fps = fps
        orientation = "XYZ"
        self.frames = frames
    }

    /// `limit` reads only so many frames from the start, for a quick look. `part`: only the frames of these seconds of the
    /// video, so a short clip out of a long file is quick and small in memory. A few frames more on both sides, the gyro of
    /// a frame reaches over. `accel`: also the accelerometer.
    public init(url: URL, limit: Int = .max, part: ClosedRange<Double>? = nil, accel: Bool = false, stopped: () -> Bool = { false }) throws {
        let mp4 = try CameraFile(url: url)
        guard let track = mp4.tracks.first(where: { $0.format == "rtmd" }), let picture = mp4.tracks.first(where: { $0.handler == "vide" }) else { throw Problem.noMotion }
        file = url.lastPathComponent
        width = picture.width
        height = picture.height
        fps = picture.duration > 0 ? Double(picture.count) / picture.duration : 0
        let xml = mp4.cameraXML ?? ""
        model = SonyMotion.attribute("modelName", after: "<Device", in: xml)
        lensName = SonyMotion.attribute("modelName", after: "<Lens", in: xml)
        captureFPS = SonyMotion.attribute("captureFps", after: "<VideoFrame", in: xml)
        gamma = SonyMotion.attribute("value", after: "CaptureGammaEquation", in: xml)
        created = SonyMotion.attribute("value", after: "<CreationDate", in: xml)

        var found: [Frame] = [], axes = "XYZ"
        let more = 3 / max(fps, 1), wanted = part.map { $0.lowerBound - more...$0.upperBound + more }
        try mp4.each(track, part: wanted, limit: min(limit, picture.count)) { n, time, bytes in
            if n % 256 == 0, stopped() { throw CancellationError() }
            guard n < picture.count, let tags = SonyTags(bytes) else { return }
            if let written = tags.u16(0xE43A).flatMap(SonyMotion.axes) { axes = written }
            guard var frame = SonyMotion.frame(tags, time: time, axes: axes, accel: accel) else { return }
            // (the same table on every frame of a shot: one of it is enough)
            if let l = found.last?.lens, l == frame.lens { frame.lens = l }
            found.append(frame)
        }
        guard found.contains(where: { !$0.gyro.isEmpty }) else { throw Problem.noMotion }
        orientation = axes
        frames = found
    }

    private static func frame(_ tags: SonyTags, time: Double, axes: String, accel: Bool) -> Frame? {
        guard let pitchX = tags.u16(0xE407, 0), let pitchY = tags.u16(0xE407, 1),
              let sensorW = tags.u16(0xE405, 0), let sensorH = tags.u16(0xE405, 1) else { return nil }
        let pitchUnit = Double(tags.i32(0xE406) ?? 1_000_000_000) / 1000
        let cropUnit = Double(tags.i32(0xE408) ?? 1)
        let sensor = SIMD2(Double(sensorW), Double(sensorH))
        var origin = SIMD2<Double>(0, 0), size = sensor
        if let x = tags.u32(0xE409, 0), let y = tags.u32(0xE409, 1), let w = tags.u32(0xE40A, 0), let h = tags.u32(0xE40A, 1), w > 0, h > 0 {
            origin = SIMD2(Double(x), Double(y)) / cropUnit
            size = SIMD2(Double(w), Double(h)) / cropUnit
        }
        let shiftClock = Double(tags.i32(0xE40B) ?? 1_000_000)
        let lensClock = Double(tags.i32(0xE415) ?? 1_000_000)
        let rollScale = Double(tags.f32(0xE402) ?? 1000)
        let rollUnit = (tags.u8(0xE401) ?? 0) == 1 ? 1 : Double.pi / 180
        let bytes = tags.bytes
        func shift(_ tag: UInt16, _ clock: Double) -> [Reading] {
            tags.table(tag, row: 16).map { p in
                Reading(time: Double(bytes.i32(p)) / clock,
                        value: SIMD3(Double(bytes.i32(p + 4)), Double(bytes.i32(p + 8)), Double(bytes.i32(p + 12))) / 1_000_000)
            }
        }
        let roll = tags.table(0xE450, row: 10).map { p in
            Reading(time: Double(bytes.i32(p)) / shiftClock,
                    value: SIMD3(0, 0, Double(bytes.i16(p + 8)) / rollScale * rollUnit))
        }
        func imu(_ tag: UInt16, scale: UInt16, zero: UInt16, info: UInt16, unit: Double) -> [SIMD3<Float>] {
            let per = Double(tags.f32(scale) ?? 1)
            var rest = SIMD3<Double>()
            if let flags = tags.u16(info), flags & 0x8000 != 0, let x = tags.i16(zero, 0), let y = tags.i16(zero, 1), let z = tags.i16(zero, 2) {
                rest = SIMD3(Double(x), Double(y), Double(z))
            }
            return tags.table(tag, row: 6).map { p in
                let v = SIMD3(Double(bytes.i16(p)), Double(bytes.i16(p + 2)), Double(bytes.i16(p + 4))) - rest
                return SIMD3<Float>(SonyMotion.turn(v, axes) / per * unit)
            }
        }
        let gyroUnit = (tags.u8(0xE438) ?? 0) != 0 ? 1 : Double.pi / 180
        let accelUnit = (tags.u8(0xE448) ?? 0) != 0 ? 1 / 9.80665 : 1
        func micro(_ tag: UInt16) -> Double { Double(tags.i32(tag) ?? 0) / 1_000_000 }

        var lens: Lens?
        if let reach = tags.u32(0xE421, 1), let range = tags.ranges[0xE421], reach > 0 {
            let per = Double(bytes.f32(range.lowerBound + 9))
            let rows = tags.table(0xE421, row: 2, header: 13)
            if per > 0, rows.count > 1 {
                lens = Lens(reach: Double(reach) / 1_000_000, angles: rows.map { Double(bytes.u16($0)) / per * .pi / 180 })
            }
        }
        return Frame(time: time, start: micro(0xE40C), exposure: micro(0xE40D), readout: micro(0xE40E),
                     focal: tags.i32(0xE410, 2).flatMap { $0 > 0 ? Double($0) / 1_000_000 : nil }, sensor: sensor,
                     pitch: SIMD2(Double(pitchX), Double(pitchY)) / pitchUnit,
                     cropOrigin: origin, cropSize: size, lens: lens, straightened: tags.u8(0xE420).map { $0 != 0 },
                     sensorShift: shift(0xE40F, shiftClock), sensorRoll: roll, lensShift: shift(0xE416, lensClock),
                     lensShiftMissing: tags.u32(0xE416) == 0xFFFF_FFFF,
                     gyro: imu(0xE43B, scale: 0xE439, zero: 0xE43D, info: 0xE43E, unit: gyroUnit),
                     accel: accel ? imu(0xE44B, scale: 0xE449, zero: 0xE44D, info: 0xE44E, unit: accelUnit) : [],
                     gyroRate: Double(tags.i32(0xE435) ?? 0), accelRate: Double(tags.i32(0xE445) ?? 0),
                     gyroOffset: micro(0xE437) * 1_000_000 / Double(tags.i32(0xE436) ?? 1_000_000),
                     accelOffset: micro(0xE447) * 1_000_000 / Double(tags.i32(0xE446) ?? 1_000_000),
                     stabilizerFlag: tags.u8(0xE300).map(Int.init), iso: tags.u32(0xE301).map(Int.init))
    }

    /// Three hex digits, one for each written axis: which camera axis it is, small letter = turned around.
    static func axes(_ written: UInt16) -> String? {
        let names: [Character] = ["X", "x", "Y", "y", "Z", "z"]
        let digits = [0, 4, 8].map { Int(written >> UInt16($0)) & 0xF }
        guard digits.allSatisfy({ $0 < 6 }) else { return nil }
        return String(digits.map { names[$0] })
    }

    static func turn(_ v: SIMD3<Double>, _ axes: String) -> SIMD3<Double> {
        var out = SIMD3<Double>()
        for (i, axis) in axes.enumerated() where i < 3 {
            switch axis {
            case "X": out.x = v[i]
            case "x": out.x = -v[i]
            case "Y": out.y = v[i]
            case "y": out.y = -v[i]
            case "Z": out.z = v[i]
            case "z": out.z = -v[i]
            default: break
            }
        }
        return out
    }

    private static func attribute(_ name: String, after: String, in text: String) -> String? {
        guard let from = text.range(of: after),
              let start = text.range(of: name + "=\"", range: from.upperBound..<text.endIndex),
              let end = text.range(of: "\"", range: start.upperBound..<text.endIndex) else { return nil }
        return String(text[start.upperBound..<end.lowerBound])
    }
}
