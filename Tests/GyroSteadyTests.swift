import AVFoundation
import simd
import XCTest
@testable import Bombocut

/// A made-up camera whose turning is known, and films of a wall it shot, with the turning written into the file the way a
/// Sony camera does it.
class GyroFilmCase: XCTestCase {
    var made: [String] = []
    override func setUp() { super.setUp(); Paths.ensure(); GyroLens.last = nil }
    override func tearDown() {
        for f in made { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        made = []
        GyroLens.last = nil
        super.tearDown()
    }

    // MARK: A camera

    static let fps = 30.0, rate = 1000.0
    /// What the gyro says when nothing turns (a second, its own axes).
    static let zero = SIMD3(-0.021, 0.008, 0.004)

    /// A hand: a few swings at once. `swing`: a quick turn aside in the middle.
    static func turning(_ t: Double, swing: Bool) -> SIMD3<Double> {
        let x: Double = 0.09 * sin(t * 11) + 0.05 * sin(t * 23 + 1)
        let y: Double = 0.11 * cos(t * 9) + 0.05 * sin(t * 19 + 2)
        let z: Double = 0.06 * sin(t * 13 + 1)
        let aside: Double = swing ? 1.1 * exp(-pow((t - 1.5) / 0.12, 2)) : 0
        return SIMD3(x, y + aside, z)
    }

    /// `focal`: millimetres of the lens. `written`: whether it says so.
    func camera(_ n: Int, _ w: Int, _ h: Int, focal: Double = 50, written: Bool = true, zero: SIMD3<Double> = GyroFilmCase.zero, swing: Bool = false) -> SonyMotion {
        let count = Int(Self.rate / Self.fps * 1.2)
        let frames = (0..<n).map { k -> SonyMotion.Frame in
            let t = Double(k) / Self.fps
            return SonyMotion.Frame(time: t, start: 0.02, exposure: 0.004, readout: 0.0158, focal: written ? focal : nil,
                                    sensor: SIMD2(6192, 4128), pitch: SIMD2(0.0037, 0.0037), cropOrigin: SIMD2(0, 322), cropSize: SIMD2(6192, 3483), lens: nil,
                                    sensorShift: [], sensorRoll: [], lensShift: [], lensShiftMissing: false,
                                    gyro: (0..<count).filter { Double($0) / Self.rate < 1 / Self.fps - 1e-9 }.map { SIMD3<Float>(Self.turning(t + Double($0) / Self.rate, swing: swing) + zero) },
                                    accel: [], gyroRate: Self.rate, accelRate: Self.rate, gyroOffset: 0, accelOffset: 0, stabilizerFlag: 1, iso: 800)
        }
        return SonyMotion(width: w, height: h, fps: Self.fps, frames: frames)
    }
    func options(_ zero: SIMD3<Double> = GyroFilmCase.zero, focal: Double? = nil) -> CameraPath.Options {
        var o = CameraPath.Options()
        (o.bias, o.focal) = (zero, focal)
        return o
    }

    /// A movie of a wall filmed by the camera above, line after line, with its gyro in it. `blind`: frames that show nothing.
    func film(_ n: Int, focal: Double = 50, written: Bool = true, silent: Bool = false, swing: Bool = false, blind: Range<Int> = 0..<0, turned: Bool = false) async throws -> String {
        let w = 384, h = 216, m = camera(n, w, h, focal: focal, written: written, swing: swing), path = CameraPath(m, options(focal: focal))
        let side = 1024
        var wall = [Float](repeating: 0, count: side * side)
        var seed: UInt64 = 88172645463325252
        func dice() -> Float { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Float(seed % 2001) / 1000 - 1 }
        for (cell, weight) in [(7, 60), (17, 50), (45, 30)] as [(Int, Float)] {
            let g = side / cell + 2, dots = (0..<g * g).map { _ in dice() }
            for y in 0..<side { for x in 0..<side {
                let fx = Float(x) / Float(cell), fy = Float(y) / Float(cell), i = Int(fx), j = Int(fy), u = fx - Float(i), v = fy - Float(j), o = j * g + i
                let a = dots[o] * (1 - u) + dots[o + 1] * u, b = dots[o + g] * (1 - u) + dots[o + g + 1] * u
                wall[y * side + x] += weight * (a * (1 - v) + b * v)
            } }
        }
        let name = "gyro-test-\(UUID().uuidString).mp4", plain = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        made.append(name)
        defer { try? FileManager.default.removeItem(at: plain) }
        let writer = try AVAssetWriter(outputURL: plain, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000]])
        input.mediaTimeScale = 30
        if turned { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let far = focal / 0.0037 * Double(w) / 6192   // a pixel of the picture is one of the wall
        for k in 0..<n {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let px = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(px, [])
            let base = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(px)
            for y in 0..<h {
                let back = path.toPixel(frame: k, row: Double(y)).inverse, one = back.columns.0
                var d = back * SIMD3(0, Double(y), 1)
                for x in 0..<w {
                    var v: Float = 0
                    if !blind.contains(k) {
                        let u = Float(d.x / d.z * far) + Float(side / 2), q = Float(d.y / d.z * far) + Float(side / 2)
                        let i = min(max(Int(u), 0), side - 2), j = min(max(Int(q), 0), side - 2), fx = min(max(u - Float(i), 0), 1), fy = min(max(q - Float(j), 0), 1), o = j * side + i
                        let top = wall[o] * (1 - fx) + wall[o + 1] * fx, low = wall[o + side] * (1 - fx) + wall[o + side + 1] * fx
                        v = top * (1 - fy) + low * fy
                    }
                    let c = UInt8(min(max(v + 125, 0), 255)), p = base + y * row + x * 4
                    (p[0], p[1], p[2], p[3]) = (c, c, c, 255)
                    d += one
                }
            }
            CVPixelBufferUnlockBaseAddress(px, [])
            XCTAssertTrue(adaptor.append(px, withPresentationTime: CMTime(value: Int64(k), timescale: 30)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(n), timescale: 30))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        try SonyFile.add(m, silent: silent, to: plain, into: Paths.mediaURL(name))
        return name
    }
    func clip(_ file: String, _ seconds: Double, turned: Bool = false) -> Clip {
        var c = Clip(mediaFile: file, sourceDuration: seconds)
        (c.inPoint, c.outPoint, c.aspect) = (0.1, seconds - 0.1, turned ? 9.0 / 16 : 16.0 / 9)
        return c
    }
    func measured(_ c: Clip) async throws -> Stabilization {
        Stabilization(try await Analyzer.cameraMotion(.file(c.mediaFile), from: c.inPoint, to: c.outPoint, progress: { _ in }, isCancelled: { false }))
    }
}

/// Stabilizing by the gyro of the camera next to the picture. Everything is made up here.
final class GyroSteadyTests: GyroFilmCase {
    // MARK: Its moves as the stabilizer keeps them

    /// Where a far thing goes from frame to frame has to be the same by the camera and by the stabilizer's record, whichever
    /// way the picture is turned upright, and also for the lines read sooner or later than the middle.
    func testMovesAreThoseOfTheCamera() throws {
        let w = 1920, h = 1080, n = 40, m = camera(n, w, h), path = CameraPath(m, options())
        for turned in [CGImagePropertyOrientation.up, .down, .left, .right] {
            let g = try XCTUnwrap(GyroMotion(m, times: m.frames.map(\.time), orientation: turned))
            let a = g.analysis(options())
            XCTAssertEqual(a.aspect, turned == .left || turned == .right ? 9.0 / 16 : 16.0 / 9, accuracy: 1e-9)
            XCTAssertTrue(a.isGyro)
            XCTAssertTrue(a.readable)
            var set = SteadySettings()
            (set.way, set.power) = (.perspective, 0)   // nothing is corrected, only the lines
            let curve = try XCTUnwrap(a.curve(set))
            let W = Double(w), H = Double(h), tall = turned == .left || turned == .right ? W : H
            /// Upright place -> pixel of the file.
            func pixel(_ x: Double, _ y: Double) -> SIMD2<Double> {
                let u = x * tall, v = y * tall, c = SIMD2(W - 1, H - 1) / 2
                switch turned {
                case .down: return c + SIMD2(-u, v)
                case .right: return c + SIMD2(-v, -u)
                case .left: return c + SIMD2(v, u)
                default: return c + SIMD2(u, -v)
                }
            }
            // without its lines a frame is what the camera saw at the middle row
            for k in [5, 17, 30] {
                let warp = curve.warp(at: a.frames!.t[k]), zoom = curve.frames[k].zoom
                for (x, y) in [(0.0, 0.0), (0.2, 0.3), (-0.25, -0.4), (0.24, -0.35)] {
                    // this direction at the middle row ...
                    let middle = (H - 1) / 2, to = path.toPixel(frame: k, row: middle)
                    let p = pixel(x / zoom, y / zoom), d = to.inverse * SIMD3(p.x, p.y, 1)
                    // ... is on this line of the file
                    var q = p
                    for _ in 0..<6 { let v = path.toPixel(frame: k, row: q.y) * d; q = SIMD2(v.x, v.y) / v.z }
                    let s = warp.source(x, y), got = pixel(s.x, s.y)
                    XCTAssertLessThan(simd_distance(got, q), 0.35, "\(turned.rawValue) frame \(k) at \(x) \(y)")
                }
            }
            // and from frame to frame
            let basis = StabBasis(aspect: a.aspect), plainMoves = a.frames!.moves
            let r = (x: a.readout[0], y: a.readout[1]), lens = StabMotion.lens(plainMoves, sure: a.frames!.sure, shots: a.shots(n), basis: basis)
            let cam = StabBasis(aspect: a.aspect, lens: lens)
            let own = StabMotion.straightened(plainMoves.map { cam.strengths(basis.matrix($0)) }, t: a.frames!.t, shots: a.shots(n), basis: cam, readout: r).moves
            for k in [4, 20, 33] {
                let row = (H - 1) / 2, step = path.toPixel(frame: k, row: row) * path.toPixel(frame: k - 1, row: row).inverse
                for (x, y) in [(0.0, 0.0), (0.2, 0.3), (-0.25, -0.4)] {
                    let p = pixel(x, y), v = step * SIMD3(p.x, p.y, 1), q = SIMD2(v.x, v.y) / v.z
                    let to = cam.move(own[k]).apply(x, y)
                    XCTAssertLessThan(simd_distance(pixel(to.x, to.y), q), 0.05, "\(turned.rawValue) step \(k)")
                }
            }
        }
    }

    /// A phone without this code works the lines out from the moves: a bit rougher, but the picture is the same one.
    func testOlderVersionsDrawItToo() throws {
        let m = camera(90, 1920, 1080), g = try XCTUnwrap(GyroMotion(m, times: m.frames.map(\.time)))
        let a = g.analysis(options())
        var older = a
        older.within = nil
        for way in [StabWay.auto, .perspective, .flat, .shift, .tripod] {
            var set = SteadySettings()
            set.way = way
            let x = try XCTUnwrap(a.curve(set)), y = try XCTUnwrap(older.curve(set))
            var most = 0.0
            for k in 10..<80 {
                for (u, v) in [(0.0, 0.0), (0.8, 0.45), (-0.8, -0.45)] {
                    let p = x.warp(at: x.t[k]).source(u, v), q = y.warp(at: y.t[k]).source(u, v)
                    most = max(most, hypot(p.x - q.x, p.y - q.y) * 1080)
                }
            }
            XCTAssertLessThan(most, 3, "\(way)")
        }
        // what 1.5 and Android go by
        XCTAssertGreaterThan(a.plainPath().count, 80)
    }

    func testBackwards() throws {
        let n = 60, m = camera(n, 1920, 1080), t = m.frames.map(\.time)
        let there = try XCTUnwrap(GyroMotion(m, times: t)).analysis(options())
        let back = try XCTUnwrap(GyroMotion(m, times: t.reversed(), backwards: true)).analysis(options(), shown: t)
        let a = there.frames!.moves, b = back.frames!.moves
        XCTAssertEqual(back.readout[1], -there.readout[1], accuracy: 1e-12)
        for k in 5..<55 { XCTAssertLessThan(a[k].plus(b[n - k]).size * 1080, 1.5, "step \(k)") }
        // the same frame needs the same lines straightened
        var set = SteadySettings()
        (set.way, set.power) = (.perspective, 0)
        let x = try XCTUnwrap(there.curve(set)), y = try XCTUnwrap(back.curve(set))
        for k in [12, 30, 44] {
            let p = x.warp(at: t[k]).source(0.6, 0.4), q = y.warp(at: t[n - 1 - k]).source(0.6, 0.4)
            XCTAssertLessThan(hypot(p.x - q.x, p.y - q.y) * 1080, 0.6, "frame \(k)")
        }
    }

    // MARK: Next to the picture

    /// The picture's record of the same frames, with a bit of noise.
    private func picture(_ a: StabMotion, noise: Double = 0.00015) -> StabMotion {
        let f = a.frames!
        var s: UInt64 = 7
        func dice() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 30) - 1 }
        let m = f.moves.indices.map { i -> StabVec in var v = f.moves[i]; if i > 0 { for j in 0..<8 { v[j] += noise * dice() } }; return v }
        return StabMotion(aspect: a.aspect, t: f.t, moves: m, sure: [Double](repeating: 0.9, count: f.t.count), cuts: a.cuts, readout: a.readout)
    }

    func testFindsTheZeroAndTheLens() throws {
        for (focal, written) in [(50.0, true), (9.2, false), (85, false)] {
            let m = camera(120, 1920, 1080, focal: focal, written: written), g = try XCTUnwrap(GyroMotion(m, times: m.frames.map(\.time)))
            let p = picture(g.analysis(options(focal: written ? nil : focal)))
            let f = try XCTUnwrap(g.fit(to: p))
            XCTAssertLessThan(simd_distance(f.options.bias, Self.zero), 0.002, "\(focal) mm")
            XCTAssertLessThan(f.left, 0.1)
            if written { XCTAssertNil(f.focal) } else {
                XCTAssertEqual(try XCTUnwrap(f.focal), focal, accuracy: focal * 0.03)
                XCTAssertTrue(f.focalSure)
                // millimetres somebody typed are taken as they are
                XCTAssertEqual(try XCTUnwrap(g.fit(to: p, typed: focal)?.options.focal), focal)
            }
        }
        // times of another file
        let m = camera(60, 1920, 1080)
        XCTAssertNil(GyroMotion(m, times: m.frames.map { $0.time + 100 }))
        XCTAssertNil(GyroMotion(m, times: [0, 0.1]))
    }

    /// Where the picture got lost the gyro comes in, everywhere else it stays as it was.
    func testTheBetterOfThemOnEveryFrame() throws {
        let m = camera(120, 1920, 1080, swing: true), g = try XCTUnwrap(GyroMotion(m, times: m.frames.map(\.time)))
        let gyro = g.analysis(options()), whole = picture(gyro)
        let same = try XCTUnwrap(whole.rescued(by: gyro))
        XCTAssertEqual(same.lost, [])
        XCTAssertEqual(same.motion, whole)
        // the camera travels: a slow difference that is no mistake
        var f = whole.frames!
        for i in 1..<120 { f.moves[i][0] += 0.003 * sin(Double(i) / 30); f.moves[i][3] += 0.001 }
        let walking = StabMotion(aspect: whole.aspect, t: f.t, moves: f.moves, sure: f.sure, cuts: [], readout: whole.readout)
        XCTAssertEqual(try XCTUnwrap(walking.rescued(by: gyro)).lost, [])
        // in the swing it says nothing moved, and is sure of it
        for i in 42..<49 { f.moves[i] = StabVec() }
        let bad = StabMotion(aspect: whole.aspect, t: f.t, moves: f.moves, sure: f.sure, cuts: [], readout: whole.readout)
        let r = try XCTUnwrap(bad.rescued(by: gyro))
        XCTAssertTrue(Set(43..<48).isSubset(of: Set(r.lost)), "\(r.lost)")
        XCTAssertTrue(r.lost.allSatisfy { (39...52).contains($0) }, "\(r.lost)")
        let now = r.motion.frames!.moves, right = walking.frames!.moves
        for i in 43..<48 { XCTAssertLessThan(now[i].minus(right[i]).size * 1080, 4, "frame \(i)") }
        XCTAssertEqual(now[20], bad.frames!.moves[20])
    }

    /// Going there and back changes nothing on the way, and a project keeps only what can't be read again quickly.
    func testChangingWhatItGoesBy() async throws {
        let c = clip(try await film(110, blind: 50..<56), 110.0 / 30), f = try XCTUnwrap(GyroFile(c)), plain = try await measured(c), bad = try XCTUnwrap(plain.motion)
        var untold = plain
        XCTAssertFalse(untold.take(.auto), "nothing is known of a gyro yet")
        var st = try await SteadyBy.add(f, to: plain, by: .auto)
        XCTAssertGreaterThan(st.helped, 4)
        XCTAssertNotEqual(st.motion, bad)
        XCTAssertFalse(st.motion!.isGyro)
        XCTAssertNil(st.gyro?.other)
        XCTAssertEqual(st.byPicture, bad, "what the picture said is kept")
        let mixed = st
        XCTAssertTrue(st.take(.picture))
        XCTAssertEqual(st.motion, bad)
        XCTAssertEqual(st.path, plain.path)
        XCTAssertEqual(st.helped, 0)
        XCTAssertTrue(st.take(.auto))
        XCTAssertEqual(st, mixed)
        XCTAssertFalse(st.take(.gyro), "that one is read again")
        XCTAssertEqual(st, mixed)
        var alone = try await SteadyBy.add(f, to: st, by: .gyro)
        XCTAssertTrue(alone.motion!.isGyro)
        XCTAssertEqual(alone.byPicture, bad)
        XCTAssertEqual(alone.path, alone.motion!.plainPath())
        XCTAssertTrue(alone.take(.auto))
        XCTAssertEqual(alone, mixed)

        // through a file, also one that an app without this code has saved (it keeps what it doesn't know)
        let file = try ProjectCoder.encode(st)
        XCTAssertEqual(try ProjectCoder.decode(Stabilization.self, from: file), st)
        let older = try ProjectCoder.decode(OlderStabilization.self, from: file)
        XCTAssertEqual(older.motion?.moves, st.motion?.moves)
        XCTAssertEqual(try ProjectCoder.decode(Stabilization.self, from: ProjectCoder.encode(older)), st)
        // a phone measured it again: the record is there, but no longer true
        var again = st
        again.motion = StabMotion(aspect: bad.aspect, t: bad.frames!.t, moves: bad.frames!.moves.map { $0.times(1.01) }, sure: bad.frames!.sure, cuts: [], readout: bad.readout)
        XCTAssertNil(again.gyroRecord)
        XCTAssertFalse(again.take(.auto))
        XCTAssertEqual(again.byPicture, again.motion)
        // measured again here: what the person wanted stays, what came out goes
        st.gyro?.typed = 35
        let new = Stabilization(bad, like: st)
        XCTAssertEqual(new.gyro, SteadyGyro(by: .auto, typed: 35))
    }

    /// A clip that was cut since it was measured keeps the whole analysis, and all of it finds its gyro.
    func testATrimmedClip() async throws {
        var c = clip(try await film(110, blind: 50..<56), 110.0 / 30)
        let plain = try await measured(c)
        (c.inPoint, c.outPoint) = (1.4, 2.1)
        let st = try await SteadyBy.add(try XCTUnwrap(GyroFile(c)), to: plain, by: .gyro)
        XCTAssertTrue(st.motion!.isGyro, st.gyro?.why ?? "")
    }

    /// Another movement than the one written down (a file put together from two): the picture is taken, and the gyro alone
    /// only when somebody insists.
    func testAGyroThatDoesNotBelong() async throws {
        let one = try await film(90, swing: true), c = clip(one, 3), plain = try await measured(c)
        var f = plain.motion!.frames!
        for i in f.moves.indices { f.moves[i] = f.moves[i].times(-1) }
        let wrong = Stabilization(StabMotion(aspect: plain.motion!.aspect, t: f.t, moves: f.moves, sure: f.sure, cuts: [], readout: plain.motion!.readout)), file = try XCTUnwrap(GyroFile(c))
        let st = try await SteadyBy.add(file, to: wrong, by: .auto)
        XCTAssertEqual(st.gyro?.why, SteadyBy.Why.differs.rawValue)
        XCTAssertEqual(st.motion, wrong.motion)
        var own = try await SteadyBy.add(file, to: wrong, by: .gyro)
        XCTAssertTrue(own.motion!.isGyro)
        XCTAssertEqual(own.gyro?.why, SteadyBy.Why.differs.rawValue)
        XCTAssertTrue(own.take(.auto))
        XCTAssertEqual(own.motion, wrong.motion, "automatic doesn't mix it in")
    }

    /// `Stabilization` as the iPhone app 1.6 has it.
    private struct OlderStabilization: Codable {
        struct Motion: Codable { var extra = Extra(); var aspect: Double; var times: String; var moves: String; var sure: String; var cuts: [Int]; var readout: [Double]; var guess: [Double]? }
        var extra = Extra()
        var strength: Double, path: [PathSample], mode: StabMode, maxZoom: Double
        var motion: Motion?, way: StabWay?, power: Double?, movingZoom: Bool?, fixWobble: Bool?
    }

    /// A clip that was stabilized before stays as it was until somebody chooses.
    func testOlderClipsStay() throws {
        let m = camera(60, 1920, 1080), p = picture(try XCTUnwrap(GyroMotion(m, times: m.frames.map(\.time))).analysis(options()))
        let st = Stabilization(p), file = try ProjectCoder.encode(st)
        XCTAssertFalse(String(decoding: file, as: UTF8.self).contains("gyro"))
        let back = try ProjectCoder.decode(Stabilization.self, from: file)
        XCTAssertEqual(back, st)
        XCTAssertNil(back.gyroRecord)
        XCTAssertEqual(back.byPicture, p)
    }

    // MARK: A whole file

    /// The camera's notes are read, the zero is found by the picture, and what comes out is as calm.
    func testFromAFile() async throws {
        for turned in [false, true] {
            let c = clip(try await film(90, turned: turned), 3, turned: turned), f = try XCTUnwrap(GyroFile(c))
            let found = await GyroCamera.of(c), camera = try XCTUnwrap(found)
            XCTAssertEqual(camera.answer, .recommended)
            XCTAssertFalse(camera.needsFocal)
            let plain = try await measured(c), st = try await SteadyBy.add(f, to: plain, by: .auto)
            XCTAssertEqual(st.gyroRecord?.why, SteadyBy.Why.enough.rawValue, "turned \(turned), helped \(st.helped)")
            XCTAssertEqual(st.motion, plain.motion, "a picture measured well stays")
            let by = try await SteadyBy.add(f, to: st, by: .gyro)
            XCTAssertTrue(by.motion!.isGyro)
            // both take the same shake out
            let a = plain.motion!.frames!.moves, b = by.motion!.frames!.moves
            var off = 0.0, all = 0.0
            for i in 3..<a.count - 3 { off += pow(a[i].minus(b[i]).first(3).size, 2); all += pow(a[i].first(3).size, 2) }
            XCTAssertLessThan((off / all).squareRoot(), 0.12, "turned \(turned)")
        }
    }

    func testABlindPictureAndTheLens() async throws {
        let c = clip(try await film(110, focal: 40, written: false, blind: 50..<56), 110.0 / 30), f = try XCTUnwrap(GyroFile(c))
        let camera = await GyroCamera.of(c)
        XCTAssertEqual(camera?.needsFocal, true)
        let plain = try await measured(c), st = try await SteadyBy.add(f, to: plain, by: .auto)
        XCTAssertEqual(st.gyroRecord?.why, SteadyBy.Why.helped.rawValue)
        XCTAssertGreaterThan(st.helped, 4)
        XCTAssertEqual(try XCTUnwrap(st.gyro?.found), 40, accuracy: 2)
        XCTAssertNil(st.gyro?.typed)
        // typed by somebody, and the next clip begins with it
        let own = try await SteadyBy.add(f, to: st, by: .gyro, typed: 41)
        XCTAssertEqual(own.gyro?.typed, 41)
        XCTAssertTrue(own.motion!.isGyro)
        GyroLens.last = 41
        let next = try await SteadyBy.add(f, to: plain, by: .auto)
        XCTAssertEqual(next.gyro?.typed, 41)
        XCTAssertEqual(try XCTUnwrap(next.gyro?.found), 40, accuracy: 2)
        GyroLens.last = 9   // another lens
        let other = try await SteadyBy.add(f, to: plain, by: .auto)
        XCTAssertNil(other.gyro?.typed)
    }

    func testALensThatKeepsItsMovementToItself() async throws {
        let c = clip(try await film(60, silent: true), 2), f = try XCTUnwrap(GyroFile(c))
        let camera = await GyroCamera.of(c)
        XCTAssertEqual(camera?.answer, .impossible)
        let plain = try await measured(c), st = try await SteadyBy.add(f, to: plain, by: .gyro)
        XCTAssertEqual(st.motion, plain.motion)
        XCTAssertEqual(st.gyro?.why, SteadyBy.Why.silent.rawValue)
        XCTAssertEqual(st.gyro?.by, .auto, "the gyro can't be chosen")
        let words = GyroWords(st, try XCTUnwrap(camera))
        XCTAssertFalse(words.good)
        XCTAssertEqual(words.label, loc("Not possible"))
    }

    /// The reversed copy has no gyro of its own, the original's is used, wherever between two frames the clip was cut.
    func testAReversedClip() async throws {
        let file = try await film(90)
        for out in [2.9, 2.9 + 0.5 / 30, 2.9 + 0.8 / 30] {
            var forward = clip(file, 3)
            forward.outPoint = out
            let copy = try await Reverser.reverse(Paths.mediaURL(forward.mediaFile), from: forward.inPoint, to: forward.outPoint) { _ in }
            made.append(copy.lastPathComponent)
            let length = try await AVURLAsset(url: copy).load(.duration).seconds
            let c = forward.reversing(to: copy.lastPathComponent, length: length), f = try XCTUnwrap(GyroFile(c))
            XCTAssertEqual(f.file, forward.mediaFile)
            let there = await GyroCamera.of(c)
            XCTAssertNotNil(there)
            let plain = try await measured(c), whole = try await SteadyBy.add(f, to: plain, by: .auto), st = try await SteadyBy.add(f, to: whole, by: .gyro)
            XCTAssertEqual(whole.gyroRecord?.why, SteadyBy.Why.enough.rawValue, "out \(out)")
            XCTAssertTrue(st.motion!.isGyro)
            let a = plain.motion!.frames!.moves, b = st.motion!.frames!.moves
            var off = 0.0, all = 0.0
            for i in 3..<a.count - 3 { off += pow(a[i].minus(b[i]).first(3).size, 2); all += pow(a[i].first(3).size, 2) }
            XCTAssertLessThan((off / all).squareRoot(), 0.12, "out \(out)")
        }
    }

    // MARK: Words and long files

    /// Every reason has its sentence in both languages, and no other than the one the reader's own tests know.
    func testWords() throws {
        func text(_ key: String, _ code: String) throws -> String {
            // (next to the language that is on: the app's own bundle on a phone, the framework's on a Mac)
            let b = try XCTUnwrap(Bundle(url: AppLanguage.bundle.bundleURL.deletingLastPathComponent().appendingPathComponent(code + ".lproj")))
            return b.localizedString(forKey: key, value: "?", table: nil)
        }
        var a = GyroAdvice(camera(30, 1920, 1080))
        // (the ones the app says: why the gyro can't be used)
        for r in [GyroAdvice.Reason.lensSilent, .sensorSilent, .noGyro] {
            a.reason = r
            XCTAssertEqual(try text(a.why(.english), "cs"), a.why(.czech))
        }
        for r in [GyroAdvice.Answer.recommended, .notRecommended, .impossible] {
            a.answer = r
            XCTAssertEqual(try text(a.label(.english), "cs"), a.label(.czech))
        }
        let k = GyroCamera(camera(60, 1920, 1080))
        var st = Stabilization(StabMotion(aspect: 1, t: [0, 0.1, 0.2], moves: [StabVec(), StabVec(), StabVec()], sure: [1, 1, 1], cuts: [], readout: [0, 0]))
        XCTAssertTrue(GyroWords(st, k).good, "measured by a version without the gyro")
        for why in [SteadyBy.Why.helped, .enough, .silent, .still, .differs, .focal, .brief, .gone] {
            st.gyro = SteadyGyro(why: why.rawValue, made: st.motion!.mark)
            let w = GyroWords(st, k)
            XCTAssertEqual(w.good, why == .helped)
            // a reason only where the gyro can't be used, and a short one
            XCTAssertEqual(w.why.isEmpty, [.helped, .enough, .still].contains(why), "\(why)")
            XCTAssertEqual(w.label, loc(why == .helped ? "Recommended" : w.why.isEmpty ? "Not needed" : "Not possible"))
            if !w.why.isEmpty { XCTAssertTrue(w.why.hasSuffix("."), w.why) }
            XCTAssertLessThan(w.why.count, 60, w.why)
        }
    }

    func testMillimetres() {
        XCTAssertEqual(GyroWords.millimetres("9"), 9)
        XCTAssertEqual(GyroWords.millimetres(" 9,2 mm "), 9.2)
        XCTAssertEqual(GyroWords.millimetres("0.5"), 3)
        for bad in ["", "abc", "-5", "0"] { XCTAssertNil(GyroWords.millimetres(bad), bad) }
        XCTAssertEqual(GyroWords.millimetres(9.0), "9")
        XCTAssertEqual(GyroWords.millimetres(GyroWords.millimetres(9.24)), 9.2)
    }

    /// The sound of an hour has 170 million samples in the index. They are never gone through, and only the seconds that are
    /// asked for are read.
    func testALongFile() throws {
        let m = camera(120, 384, 216), empty = FileManager.default.temporaryDirectory.appendingPathComponent("gyro-long-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: empty) }
        try SonyFile.bare(m, sound: 170_000_000, to: empty)
        let begin = Date(), before = Self.memory()
        let whole = try SonyMotion(url: empty), part = try SonyMotion(url: empty, part: 1...2)
        XCTAssertLessThan(Date().timeIntervalSince(begin), 1)
        XCTAssertLessThan(Self.memory() - before, 40_000_000)
        XCTAssertEqual(whole.frames.count, 120)
        XCTAssertEqual(whole.fps, 30, accuracy: 0.01)
        XCTAssertTrue(whole.frames[0].accel.isEmpty)
        XCTAssertGreaterThan(part.frames.count, 30)
        XCTAssertLessThan(part.frames.count, 40)
        XCTAssertEqual(part.frames[0].time, 0.9, accuracy: 0.04)
        XCTAssertThrowsError(try SonyMotion(url: empty, stopped: { true })) { XCTAssertTrue($0 is CancellationError) }
    }
    private static func memory() -> Int {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return ok == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    // MARK: Drawn

    /// How much the finished picture of a project shakes, measured from its frames as an export makes them.
    @MainActor private func shake(_ p: Project) async throws -> Double {
        LookStore.shared.clear()
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let size = CGSize(width: 384, height: 216), built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 30), reader = try AVAssetReader(asset: built.composition)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = built.videoComposition
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        var plane = SteadyReader.Plane()
        let m = SteadyMeasure(w: 384, h: 216)
        while let sb = out.copyNextSampleBuffer() {
            guard let px = CMSampleBufferGetImageBuffer(sb) else { continue }
            m.add(sb.presentationTimeStamp.seconds) { _ = plane.load(px, w: 384, h: 216); plane.write(to: $0, .up) }
        }
        let moves = try XCTUnwrap(m.finish(lines: false).frames).moves
        XCTAssertGreaterThan(moves.count, 50)
        var sum = 0.0
        for i in 3..<moves.count - 2 { sum += pow(moves[i].minus(moves[i - 1]).first(3).size, 2) }
        return (sum / Double(moves.count)).squareRoot() * 1080
    }

    /// The gyro's analysis is drawn like any other: a clip, slowed down, backwards, over another video, in a Stack.
    @MainActor func testDrawnEverywhere() async throws {
        let c = clip(try await film(90), 3)
        func gyro(_ c: Clip) async throws -> Stabilization {
            var st = try await SteadyBy.add(try XCTUnwrap(GyroFile(c)), to: try await measured(c), by: .gyro)
            XCTAssertTrue(st.motion!.isGyro)
            st.steady.calm = 0.5
            return st
        }
        func project(_ c: Clip) -> Project { var p = Project(name: "Gyro"); p.clips = [c]; p.canvas = Canvas(ratioW: 16, ratioH: 9); return p }
        let st = try await gyro(c), shaky = try await shake(project(c))
        XCTAssertGreaterThan(shaky, 5)
        var x = c
        x.stabilization = st
        let calm = try await shake(project(x))
        XCTAssertLessThan(calm, shaky * 0.25, "a clip")

        (x.speed, x.stabilization) = (0.5, nil)
        let slow = try await shake(project(x))
        x.stabilization = st
        let slowCalm = try await shake(project(x))
        XCTAssertLessThan(slowCalm, slow * 0.35, "slowed down")

        // cut in two, each half goes by its own part of the same analysis
        x.speed = 1
        var y = x
        (y.id, x.outPoint, y.inPoint) = (UUID(), 1.5, 1.5)
        var p = project(x)
        p.clips.append(y)
        let halves = try await shake(p)
        XCTAssertLessThan(halves, shaky * 0.3, "cut in two")
        var stack = ClipStack(clipIDs: p.clips.map(\.id))
        stack.opacity = 0.9
        p.stacks = [stack]
        let stacked = try await shake(p)
        XCTAssertLessThan(stacked, shaky * 0.3, "in a Stack")
        StackStore.shared.update(Project(name: "none"))

        let copy = try await Reverser.reverse(Paths.mediaURL(c.mediaFile), from: c.inPoint, to: c.outPoint) { _ in }
        made.append(copy.lastPathComponent)
        let length = try await AVURLAsset(url: copy).load(.duration).seconds
        var back = c.reversing(to: copy.lastPathComponent, length: length)
        back.stabilization = try await gyro(back)
        let backwards = try await shake(project(back))
        XCTAssertLessThan(backwards, shaky * 0.25, "backwards")

        var layer = Overlay(kind: .video(file: c.mediaFile, sourceDuration: 3, inPoint: c.inPoint), start: 0, duration: c.outPoint - c.inPoint)
        layer.aspect = 16.0 / 9
        layer.transform.scale = Double(1 / layer.baseFraction(canvasAspect: 16.0 / 9).width)
        layer.stabilization = st
        var over = project(c)
        over.overlays = [layer]
        let above = try await shake(over)
        XCTAssertLessThan(above, shaky * 0.25, "a video layer")
        OverlayStore.shared.update(Project(name: "none"))
    }

    /// The disk with the original is away: what is measured stays and says so, nothing breaks.
    func testWithoutTheOriginal() async throws {
        let c = clip(try await film(60), 2), f = try XCTUnwrap(GyroFile(c)), st = try await SteadyBy.add(f, to: try await measured(c), by: .auto)
        try FileManager.default.removeItem(at: f.url)
        var gone = c
        gone.outPoint = 1.2   // (not one it remembers)
        let camera = await GyroCamera.of(gone)
        XCTAssertNil(camera)
        do { _ = try await SteadyBy.add(f, to: st, by: .gyro); XCTFail("no file") } catch { XCTAssertTrue(error is SteadyBy.Problem) }
        var by = st
        XCTAssertTrue(by.take(.picture))
        XCTAssertNotNil(by.motion?.curve(SteadySettings()))
    }

    /// A packet that can't be read and a frame more than there are packets are no reason to give up.
    func testNotesWithAHole() throws {
        var m = camera(120, 1920, 1080)
        let times = m.frames.map(\.time) + [4.0], whole = try XCTUnwrap(GyroMotion(m, times: m.frames.map(\.time))).analysis(options())
        m.frames.remove(at: 60)
        let g = try XCTUnwrap(GyroMotion(m, times: times)), a = g.analysis(options())
        XCTAssertEqual(a.frames!.t.count, 121)
        for i in [59, 60, 61, 62, 100] { XCTAssertLessThan(a.frames!.moves[i].minus(whole.frames!.moves[i]).size * 1080, 4, "frame \(i)") }
        XCTAssertNil(GyroMotion(m, times: m.frames.map { $0.time * 1.5 }))
    }
}

/// Puts the movement of a camera into a movie the way Sony does it: a track of small packets beside the picture.
/// (Piece by piece: GitHub's older compiler gives up on long sums.)
enum SonyFile {
    /// Bytes put together one number after another, the big end first.
    private struct Bytes {
        var all: [UInt8] = []
        mutating func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { all.append(contentsOf: $0) } }
        mutating func words(_ v: [UInt32]) { for x in v { put(x) } }
        mutating func shorts(_ v: [UInt16]) { for x in v { put(x) } }
        mutating func text(_ t: String) { all.append(contentsOf: Array(t.utf8)) }
        /// A box of an MP4: how long, what it is, what is in it.
        mutating func box(_ kind: String, _ go: (inout Bytes) -> Void) {
            var inner = Bytes()
            go(&inner)
            put(UInt32(inner.all.count + 8))
            text(kind)
            all.append(contentsOf: inner.all)
        }
        /// A tag of a packet.
        mutating func tag(_ t: UInt16, _ go: (inout Bytes) -> Void) {
            var inner = Bytes()
            go(&inner)
            put(t)
            put(UInt16(inner.all.count))
            all.append(contentsOf: inner.all)
        }
        mutating func micro(_ t: UInt16, _ seconds: Double) { let v = Int32(seconds * 1_000_000); tag(t) { $0.put(v) } }
    }

    private static func packet(_ f: SonyMotion.Frame, silent: Bool) -> [UInt8] {
        var b = Bytes()
        b.put(UInt16(0x001C))
        b.all.append(contentsOf: [UInt8](repeating: 0, count: 26))
        b.tag(0xE300) { $0.put(UInt8(silent ? 0 : 1)) }
        b.tag(0xE405) { $0.shorts([6192, 4128]) }
        b.tag(0xE406) { $0.put(Int32(1_000_000_000)) }
        b.tag(0xE407) { $0.shorts([3700, 3700]) }
        b.tag(0xE409) { $0.words([0, 322]) }
        b.tag(0xE40A) { $0.words([6192, 3483]) }
        b.tag(0xE40B) { $0.put(Int32(1_000_000)) }
        b.micro(0xE40C, f.start)
        b.micro(0xE40D, f.exposure)
        b.micro(0xE40E, f.readout)
        if let mm = f.focal {
            let v = UInt32(mm * 1_000_000)
            b.tag(0xE410) { $0.words([0, 0, v]) }
        }
        b.tag(0xE416) { $0.words([silent ? 0xFFFF_FFFF : 0, 16]) }
        b.tag(0xE435) { $0.put(Int32(f.gyroRate)) }
        b.tag(0xE436) { $0.put(Int32(1_000_000)) }
        b.micro(0xE437, f.gyroOffset)
        b.tag(0xE439) { $0.put(Float(65.5).bitPattern) }   // steps in a degree a second
        b.tag(0xE43A) { $0.put(UInt16(0x420)) }
        b.tag(0xE43B) { t in
            t.words([UInt32(f.gyro.count), 6])
            for g in f.gyro {
                for k in 0..<3 {
                    let steps: Double = Double(g[k]) * 180 / Double.pi * 65.5
                    t.put(Int16(steps.rounded()))
                }
            }
        }
        return b.all
    }

    static func add(_ m: SonyMotion, silent: Bool, to from: URL, into: URL) throws {
        var file = Bytes(all: [UInt8](try Data(contentsOf: from)))
        func number(_ at: Int, _ bytes: Int) -> Int {
            var v = 0
            for i in 0..<bytes { v = v << 8 | Int(file.all[at + i]) }
            return v
        }
        var at = 0, moov: Range<Int>?
        while at + 8 <= file.all.count {
            var n = number(at, 4)
            if n == 1 { n = number(at + 8, 8) }
            if n == 0 { n = file.all.count - at }
            if String(decoding: file.all[(at + 4)..<(at + 8)], as: UTF8.self) == "moov" { moov = at..<at + n }
            at += n
        }
        guard let moov else { throw CocoaError(.fileReadCorruptFile) }
        let index = Array(file.all[(moov.lowerBound + 8)..<moov.upperBound]), name = moov.lowerBound + 4
        file.all.replaceSubrange(name..<name + 4, with: Array("free".utf8))
        let packets = m.frames.map { packet($0, silent: silent) }
        let start = UInt32(file.all.count + 8), count = UInt32(packets.count), step: UInt32 = 1000
        file.box("mdat") { for p in packets { $0.all.append(contentsOf: p) } }
        let sizes = packets.map { UInt32($0.count) }
        file.box("moov") { v in
            v.all.append(contentsOf: index)
            track(&v, "meta", "rtmd", scale: 30_000, step: step, count: count, sizes: sizes, at: start)
        }
        try Data(file.all).write(to: into)
    }

    /// Only the notes, a picture track without a picture, and a sound of so many samples that isn't there either.
    static func bare(_ m: SonyMotion, sound: UInt32, to: URL) throws {
        var file = Bytes()
        let packets = m.frames.map { packet($0, silent: false) }, count = UInt32(packets.count), sizes = packets.map { UInt32($0.count) }
        file.box("mdat") { for p in packets { $0.all.append(contentsOf: p) } }
        file.box("moov") { v in
            track(&v, "vide", "avc1", scale: 30_000, step: 1000, count: count, sizes: nil, at: 8, size: (UInt32(m.width), UInt32(m.height)))
            track(&v, "soun", "twos", scale: 48_000, step: 1, count: sound, sizes: nil, at: 8)
            track(&v, "meta", "rtmd", scale: 30_000, step: 1000, count: count, sizes: sizes, at: 8)
        }
        try Data(file.all).write(to: to)
    }

    /// One track with all its samples in one chunk. `sizes` nil: four bytes each.
    private static func track(_ v: inout Bytes, _ handler: String, _ format: String, scale: UInt32, step: UInt32, count: UInt32, sizes: [UInt32]?, at: UInt32, size: (UInt32, UInt32) = (0, 0)) {
        let long = UInt32(truncatingIfNeeded: UInt64(count) * UInt64(step))
        v.box("trak") { trak in
            trak.box("tkhd") { h in
                h.words([1, 0, 0, 77, 0, long / 50, 0, 0, 0, 0])
                h.words([0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000])
                h.words([size.0 << 16, size.1 << 16])
            }
            trak.box("mdia") { mdia in
                mdia.box("mdhd") { h in h.words([0, 0, 0, scale, long]); h.shorts([0x55C4, 0]) }
                mdia.box("hdlr") { h in h.words([0, 0]); h.text(handler); h.words([0, 0, 0]); h.put(UInt8(0)) }
                mdia.box("minf") { minf in
                    minf.box("nmhd") { $0.words([0]) }
                    minf.box("dinf") { d in d.box("dref") { r in r.words([0, 1]); r.box("url ") { $0.words([1]) } } }
                    minf.box("stbl") { t in
                        t.box("stsd") { s in s.words([0, 1]); s.box(format) { e in e.shorts([0, 0, 0, 1]) } }
                        t.box("stts") { $0.words([0, 1, count, step]) }
                        t.box("stsc") { $0.words([0, 1, 1, count, 1]) }
                        t.box("stsz") { s in s.words([0, sizes == nil ? 4 : 0, count]); for n in sizes ?? [] { s.put(n) } }
                        t.box("stco") { $0.words([0, 1, at]) }
                    }
                }
            }
        }
    }
}
