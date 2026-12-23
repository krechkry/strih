import XCTest
import simd
@testable import SonyMotion

/// Everything here is made up in the test, no footage is needed (and none may be in the repository).
final class ReaderTests: XCTestCase {
    func testTagsAndNestedBlocks() throws {
        var packet = Packet()
        packet.add(0xE40D, be(Int32(8000)))
        packet.add(0x8300, tagged(0xE301, be(UInt32(800))))
        let tags = try XCTUnwrap(SonyTags(packet.data))
        XCTAssertEqual(tags.i32(0xE40D), 8000)
        XCTAssertEqual(tags.u32(0xE301), 800)
        XCTAssertNil(tags.u32(0xE999))
        XCTAssertNil(tags.u32(0xE301, 1), "reading behind the end of a tag")
    }

    func testEmptyTables() throws {
        var packet = Packet()
        packet.add(0xE416, be(UInt32(0xFFFF_FFFF)) + be(UInt32(16)))
        packet.add(0xE40F, be(UInt32(0)) + be(UInt32(16)))
        packet.add(0xE43B, be(UInt32(500)) + be(UInt32(6)) + [UInt8](repeating: 0, count: 12))
        let tags = try XCTUnwrap(SonyTags(packet.data))
        XCTAssertTrue(tags.table(0xE416, row: 16).isEmpty)
        XCTAssertTrue(tags.table(0xE40F, row: 16).isEmpty)
        XCTAssertEqual(tags.table(0xE43B, row: 6).count, 2, "a table that promises more rows than it has")
    }

    func testRubbishDoesNotCrash() {
        XCTAssertNil(SonyTags(Data()))
        XCTAssertNil(SonyTags(Data(repeating: 0xFF, count: 200)))
        var cut = Packet(); cut.add(0xE43B, be(UInt32(4)) + be(UInt32(6)) + [UInt8](repeating: 1, count: 24))
        for length in stride(from: 0, to: cut.data.count, by: 3) { _ = SonyTags(cut.data.prefix(length))?.table(0xE43B, row: 6) }
    }

    func testAxes() {
        XCTAssertEqual(SonyMotion.axes(0x420), "XYZ")
        XCTAssertEqual(SonyMotion.axes(0x531), "xyz")
        XCTAssertNil(SonyMotion.axes(0x426))
        XCTAssertEqual(SonyMotion.turn(SIMD3(1, 2, 3), "XYZ"), SIMD3(1, 2, 3))
        XCTAssertEqual(SonyMotion.turn(SIMD3(1, 2, 3), "yXz"), SIMD3(2, -1, -3))
    }

    func testWholeFile() throws {
        let file = try movie(frames: 5) { n in
            var p = Packet.camera()
            p.add(0xE43B, be(UInt32(2)) + be(UInt32(6)) + [655, 0, -655, 1310, 0, 0].flatMap { be(Int16($0)) })
            p.add(0xE40F, be(UInt32(1)) + be(UInt32(16)) + [2000, 500_000, -250_000, 0].flatMap { be(Int32($0)) })
            p.add(0xE416, be(UInt32(n == 0 ? 0 : 0xFFFF_FFFF)) + be(UInt32(16)))
            return p
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let m = try SonyMotion(url: file)
        XCTAssertEqual(m.frames.count, 5)
        XCTAssertEqual(m.width, 3840); XCTAssertEqual(m.height, 2160)
        XCTAssertEqual(m.fps, 25, accuracy: 1e-9)
        let f = m.frames[3]
        XCTAssertEqual(f.time, 3.0 / 25, accuracy: 1e-9)
        XCTAssertEqual(f.exposure, 0.008, accuracy: 1e-9)
        XCTAssertEqual(f.pitch.x, 0.0037, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(f.focal), 50, accuracy: 1e-9)
        XCTAssertEqual(f.gyro.count, 2)
        XCTAssertEqual(f.gyro[0].x, 10 * .pi / 180, accuracy: 1e-6)
        XCTAssertEqual(f.gyro[0].z, -10 * .pi / 180, accuracy: 1e-6)
        XCTAssertEqual(f.gyroOffset, -0.003, accuracy: 1e-9)
        XCTAssertEqual(f.sensorShift[0].time, 0.002, accuracy: 1e-9)
        XCTAssertEqual(f.sensorShift[0].value.x, 0.5, accuracy: 1e-9)
        XCTAssertFalse(m.frames[0].lensShiftMissing, "zero rows: the lens stands still")
        XCTAssertTrue(f.lensShiftMissing, "0xFFFFFFFF rows: the lens moved and did not say how")
    }

    func testLensThatDoesNotTalk() throws {
        let file = try movie(frames: 2) { _ in
            var p = Packet.camera(focal: nil)
            p.add(0xE43B, be(UInt32(1)) + be(UInt32(6)) + [0, 0, 0].flatMap { be(Int16($0)) })
            return p
        }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(try SonyMotion(url: file).frames[0].focal)
    }

    func testFileWithoutMotion() throws {
        let file = try movie(frames: 2) { _ in Packet.camera() }
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try SonyMotion(url: file))
        let text = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("this is not a video at all, only a sentence".utf8).write(to: text)
        defer { try? FileManager.default.removeItem(at: text) }
        XCTAssertThrowsError(try SonyMotion(url: text))
    }
}

final class CameraPathTests: XCTestCase {
    let center = SIMD2(3839.0, 2159.0) / 2

    /// The camera pans to the right at a steady 10 degrees per second: a still thing moves to the left by f * tan(angle).
    func testPanMovesThePictureTheOtherWay() throws {
        let m = made(gyro: SIMD3(0, -10 * .pi / 180, 0))
        let path = CameraPath(m)
        let p = try XCTUnwrap(path.follow(center, from: 5, to: 6, row: center.y))
        let f = 50 / 0.0037 * 3840 / 6192
        XCTAssertEqual(p.x - center.x, -f * tan(10 * .pi / 180 / 25), accuracy: 0.01)
        XCTAssertEqual(p.y, center.y, accuracy: 0.01)
    }

    func testTiltAndRoll() throws {
        let up = CameraPath(made(gyro: SIMD3(-10 * .pi / 180, 0, 0)))
        XCTAssertGreaterThan(try XCTUnwrap(up.follow(center, from: 5, to: 6, row: center.y)).y, center.y, "tilting up pushes the picture down")
        let roll = CameraPath(made(gyro: SIMD3(0, 0, 10 * .pi / 180)))
        let side = try XCTUnwrap(roll.follow(center + SIMD2(1000, 0), from: 5, to: 6, row: center.y))
        XCTAssertEqual(side.y - center.y, -1000 * sin(10 * .pi / 180 / 25), accuracy: 0.05)
    }

    func testBiasIsTakenOut() throws {
        var o = CameraPath.Options(); o.bias = SIMD3(0.02, -0.05, 0.01)
        let p = try XCTUnwrap(CameraPath(made(gyro: o.bias), o).follow(center, from: 2, to: 9, row: center.y))
        XCTAssertEqual(simd_distance(p, center), 0, accuracy: 1e-6)
    }

    /// The sensor moves by 0.1 mm to the right, so the picture moves by 0.1 mm to the left. Switched off, nothing happens.
    func testSensorShift() throws {
        var m = made(gyro: SIMD3())
        for n in m.frames.indices {
            m.frames[n].sensorShift = [0, 0.02].map { .init(time: $0, value: SIMD3(n < 6 ? 0 : 0.1, 0, 0)) }
        }
        let p = try XCTUnwrap(CameraPath(m).follow(center, from: 2, to: 8, row: center.y))
        XCTAssertEqual(p.x - center.x, -0.1 / 0.0037 * 3840 / 6192, accuracy: 0.01)
        var o = CameraPath.Options(); o.sensorShift = false
        XCTAssertEqual(try XCTUnwrap(CameraPath(m, o).follow(center, from: 2, to: 8, row: center.y)).x, center.x, accuracy: 1e-6)
    }

    /// Lower rows are read later, so during a pan they have moved further.
    func testRollingShutter() {
        let path = CameraPath(made(gyro: SIMD3()))
        XCTAssertEqual(path.time(frame: 3, row: 2159) - path.time(frame: 3, row: 0), 0.0158 * 2159 / 2160 * 3483 / 4128, accuracy: 1e-9)
    }

    func testPixelAndRayAreInverse() throws {
        var m = made(gyro: SIMD3())
        for n in m.frames.indices {
            m.frames[n].sensorShift = [.init(time: 0, value: SIMD3(0.4, -0.3, 0))]
            m.frames[n].sensorRoll = [.init(time: 0, value: SIMD3(0, 0, 0.01))]
            m.frames[n].lens = table(reach: 14, focal: 50) { 1 + 0.0002 * $0 * $0 }
        }
        for table in [false, true] {
            var o = CameraPath.Options(); o.lensTable = table
            let path = CameraPath(m, o)
            for p in [SIMD2(0.0, 0.0), SIMD2(3839, 100), SIMD2(1200, 2000), center] {
                let back = try XCTUnwrap(path.pixel(path.ray(p, frame: 4), frame: 4, row: p.y))
                XCTAssertEqual(simd_distance(back, p), 0, accuracy: 0.02, "lens table \(table)")
            }
        }
    }

    /// The table of the lens belongs only to a picture the camera did not straighten. When the file does not say, nothing changes.
    func testLensTableFollowsTheCamerasOwnCorrection() {
        var m = made(gyro: SIMD3())
        for n in m.frames.indices { m.frames[n].lens = table(reach: 14, focal: 50) { 1 + 0.0002 * $0 * $0 } }
        func ray(_ straightened: Bool?, _ table: Bool?) -> SIMD3<Double> {
            for n in m.frames.indices { m.frames[n].straightened = straightened }
            var o = CameraPath.Options(); o.lensTable = table
            return CameraPath(m, o).ray(SIMD2(300, 200), frame: 4)
        }
        let bent = ray(nil, true), flat = ray(nil, false)
        XCTAssertGreaterThan(simd_distance(bent, flat), 1e-4)
        XCTAssertEqual(simd_distance(ray(false, nil), bent), 0, accuracy: 1e-12)
        XCTAssertEqual(simd_distance(ray(true, nil), flat), 0, accuracy: 1e-12)
        XCTAssertEqual(simd_distance(ray(nil, nil), flat), 0, accuracy: 1e-12)
    }

    /// A matrix cannot bend, so for drawing the picture gets the one focal length that fits it best, whatever the camera did.
    func testMatrixDoesNotChangeWithTheLensTable() {
        var m = made(gyro: SIMD3(0.2, -0.3, 0.5))
        for n in m.frames.indices { m.frames[n].lens = table(reach: 14, focal: 50) { 1 + 0.0002 * $0 * $0 } }
        for n in m.frames.indices { m.frames[n].straightened = true }
        let flat = CameraPath(m).homography(from: 2, to: 6)
        for n in m.frames.indices { m.frames[n].straightened = false }
        let bent = CameraPath(m).homography(from: 2, to: 6)
        for i in 0..<3 { XCTAssertEqual(simd_distance(flat[i], bent[i]), 0, accuracy: 1e-9) }
    }

    /// The comparison with another program puts its turning and its lens into our path.
    func testTurningAndLensOfSomebodyElse() throws {
        let path = CameraPath(made(gyro: SIMD3(0.2, -0.3, 0.5)))
        let times = stride(from: 0.0, through: 0.3, by: 0.001).map { $0 }
        let same = path.turning(times.map { path.orientation($0) }, at: times)
        for t in [0.01, 0.1234, 0.29] { XCTAssertEqual((same.orientation(t).inverse * path.orientation(t)).angle, 0, accuracy: 1e-6) }
        var bent = path
        bent.options.bend = 0.12; bent.options.bendMore = SIMD2(-0.19, 0.12)
        for p in [SIMD2(0.0, 0.0), SIMD2(3839, 100), SIMD2(1200, 2000)] {
            let back = try XCTUnwrap(bent.pixel(bent.ray(p, frame: 4), frame: 4, row: p.y))
            XCTAssertEqual(simd_distance(back, p), 0, accuracy: 0.05)
        }
    }

    /// The matrix for the picture engine has to say the same as following a point, on the row it was made for.
    func testHomographyAgreesWithFollow() throws {
        var m = made(gyro: SIMD3(0.2, -0.3, 0.5))
        for n in m.frames.indices {
            m.frames[n].readout = 0
            m.frames[n].sensorShift = [.init(time: 0, value: SIMD3(0.05 * Double(n), -0.02 * Double(n), 0))]
            m.frames[n].sensorRoll = [.init(time: 0, value: SIMD3(0, 0, 0.001 * Double(n)))]
        }
        let path = CameraPath(m), h = path.homography(from: 4, to: 7)
        for p in [SIMD2(100.0, 200.0), SIMD2(3700, 300), SIMD2(900, 2100)] {
            let v = h * SIMD3(p.x, p.y, 1), q = try XCTUnwrap(path.follow(p, from: 4, to: 7, row: 1079.5))
            XCTAssertEqual(simd_distance(SIMD2(v.x, v.y) / v.z, q), 0, accuracy: 1e-3)
        }
    }

    /// In Active the camera draws a shifted sensor as if the whole camera turned, corners included. In Standard it only shifts.
    func testActiveDrawsTheShiftAsATurn() throws {
        var m = made(gyro: SIMD3())
        for n in m.frames.indices {
            m.frames[n].readout = 0; m.frames[n].focal = 9
            m.frames[n].sensorShift = [.init(time: 0, value: SIMD3(n < 5 ? 0 : 0.5, 0, 0))]
        }
        let f = m.focalPixels(m.frames[0], focal: 9).x, edge = center + SIMD2(1500, 0), turn = atan(0.5 / 9)
        func moved(_ active: Bool) throws -> Double {
            var o = CameraPath.Options(); o.shiftLooksLikeTurn = active
            return try XCTUnwrap(CameraPath(m, o).follow(edge, from: 2, to: 8, row: edge.y)).x - edge.x
        }
        XCTAssertEqual(try moved(false), -0.5 / 9 * f, accuracy: 0.01)
        XCTAssertEqual(try moved(true), f * tan(atan(1500 / f) - turn) - 1500, accuracy: 0.01)

        XCTAssertNil(CameraPath(m).drawnTurn(frame: 7), "the whole sensor is used, this is Standard")
        for n in m.frames.indices { m.frames[n].cropSize = SIMD2(6192, 3483) / 1.123 }
        XCTAssertEqual(try XCTUnwrap(CameraPath(m).drawnTurn(frame: 7)).turn.angle, turn, accuracy: 1e-9)
    }

    /// The matrix for drawing and the way of a single point must be the same thing, in Active too.
    func testDrawingMatrixAgreesWithRay() throws {
        var m = made(gyro: SIMD3(0.3, -0.2, 0.4))
        for n in m.frames.indices {
            m.frames[n].sensorShift = [0, 0.02, 0.04].map { .init(time: $0, value: SIMD3(0.3 * sin(Double(n) + $0 * 25), 0.2, 0)) }
            m.frames[n].sensorRoll = [.init(time: 0, value: SIMD3(0, 0, 0.01))]
        }
        for active in [false, true] {
            var o = CameraPath.Options(); o.shiftLooksLikeTurn = active
            let path = CameraPath(m, o)
            for p in [SIMD2(0.0, 0.0), SIMD2(3839, 1500), SIMD2(700, 2159)] {
                let v = path.toPixel(frame: 6, row: p.y) * path.orientation(path.time(frame: 6, row: p.y)).act(path.ray(p, frame: 6))
                XCTAssertEqual(simd_distance(SIMD2(v.x, v.y) / v.z, p), 0, accuracy: 1e-6)
                XCTAssertEqual(simd_distance(try XCTUnwrap(path.pixel(path.ray(p, frame: 6), frame: 6, row: p.y)), p), 0, accuracy: 1e-6)
            }
        }
    }

    func testBendingAndBack() throws {
        var o = CameraPath.Options(); o.bend = 0.03
        let path = CameraPath(made(gyro: SIMD3()), o), corner = SIMD2(3839.0, 2159.0)
        XCTAssertEqual(simd_distance(try XCTUnwrap(path.pixel(path.ray(corner, frame: 1), frame: 1, row: corner.y)), corner), 0, accuracy: 0.1)
        let straight = CameraPath(made(gyro: SIMD3())).ray(corner, frame: 1), bent = path.ray(corner, frame: 1)
        XCTAssertGreaterThan(bent.x / bent.z, straight.x / straight.z, "a barrel lens squeezes the corners, so they look further out")
    }

    func testStraighteningMakesTheLensLonger() {
        var f = made(gyro: SIMD3()).frames[0]
        XCTAssertEqual(CameraPath.straightening(f), 1, "no table, nothing to correct")
        let corner = simd_length(f.sensor * f.pitch / 2)
        f.lens = table(reach: corner, focal: 50) { 1 + 0.09 * ($0 / 16) * ($0 / 16) }
        XCTAssertEqual(CameraPath.straightening(f), 1.09, accuracy: 1e-6)
    }

    /// Table of a lens with 16 rows that is longer than written by `longer` at each of them.
    private func table(reach: Double, focal: Double, longer: (Double) -> Double) -> SonyMotion.Lens {
        var angles: [Double] = []
        for row in 1...16 {
            let r = Double(row) / 16 * reach
            angles.append(atan(r / (focal * longer(Double(row)))))
        }
        return SonyMotion.Lens(reach: reach, angles: angles)
    }

}

/// 25 fps with a 50 mm lens. The gyro reads the same all the time, or what `turning` says for a second.
private func made(gyro: SIMD3<Double>, frames: Int = 10, turning: ((Double) -> SIMD3<Double>)? = nil) -> SonyMotion {
    let frames = (0..<frames).map { n in
        SonyMotion.Frame(time: Double(n) / 25, start: 0.04, exposure: 0.008, readout: 0.0158, focal: 50,
                         sensor: SIMD2(6192, 4128), pitch: SIMD2(0.0037, 0.0037), cropOrigin: SIMD2(0, 322), cropSize: SIMD2(6192, 3483), lens: nil,
                         sensorShift: [], sensorRoll: [], lensShift: [], lensShiftMissing: false,
                         gyro: (0..<80).map { turning?(Double(n) / 25 + Double($0) / 2000) ?? gyro }, accel: [], gyroRate: 2000, accelRate: 2000,
                         gyroOffset: 0, accelOffset: 0, stabilizerFlag: 0, iso: 800)
    }
    return SonyMotion(width: 3840, height: 2160, fps: 25, frames: frames)
}

final class AdviceTests: XCTestCase {
    /// Four seconds from a hand: one degree of tilt there and back, twice a second. The sensor writes its movement down.
    private func hand() -> SonyMotion {
        var m = made(gyro: SIMD3(), frames: 100) { t in SIMD3(.pi / 180 * 4 * .pi * cos(4 * .pi * t), 0, 0) }
        for n in m.frames.indices { m.frames[n].sensorShift = [.init(time: 0, value: SIMD3())] }
        return m
    }

    func testSensorStabilizationIsNoReasonToSayNo() {
        for (crop, mode) in [(1.0, SonyMotion.SteadyShot.standard), (1.123, .active)] {
            var m = hand()
            for n in m.frames.indices { m.frames[n].cropSize /= crop }
            let a = GyroAdvice(m)
            XCTAssertEqual(a.steadyShot, mode)
            XCTAssertEqual(a.answer, .recommended); XCTAssertEqual(a.reason, .sensorRecorded); XCTAssertEqual(a.use, .gyro)
            XCTAssertEqual(a.lens, .still); XCTAssertFalse(a.needsFocal); XCTAssertNil(a.next(.czech))
        }
    }

    func testStabilizationOff() {
        var m = hand()
        for n in m.frames.indices { m.frames[n].stabilizerFlag = 1; m.frames[n].sensorShift = [] }
        let a = GyroAdvice(m)
        XCTAssertEqual(a.steadyShot, .off); XCTAssertEqual(a.reason, .everythingRecorded); XCTAssertEqual(a.answer, .recommended)
    }

    /// One silent frame is enough: the lens was working.
    func testSilentLensSaysNo() {
        var m = hand()
        m.frames[60].lensShiftMissing = true
        let a = GyroAdvice(m)
        XCTAssertEqual(a.answer, .impossible); XCTAssertEqual(a.reason, .lensSilent); XCTAssertEqual(a.use, .picture); XCTAssertEqual(a.lens, .silent)
        XCTAssertNil(a.shake, "nobody knows how the picture moved")
    }

    func testLensThatWritesItsMovement() {
        var m = hand()
        for n in m.frames.indices { m.frames[n].lensShift = [.init(time: 0, value: SIMD3())] }
        XCTAssertEqual(GyroAdvice(m).reason, .lensRecorded)
    }

    func testSensorThatDoesNotWrite() {
        var m = hand()
        for n in m.frames.indices { m.frames[n].sensorShift = [] }
        let a = GyroAdvice(m)
        XCTAssertEqual(a.answer, .impossible); XCTAssertEqual(a.reason, .sensorSilent)
    }

    /// A tripod, and a slow pan on it, with the usual wrong zero of the gyro.
    func testNothingToFix() {
        for (m, what) in [(made(gyro: SIMD3(-0.03, 0.02, 0.003), frames: 100), "tripod"), (made(gyro: SIMD3(-0.03, 0.2, 0), frames: 100), "pan")] {
            var m = m
            for n in m.frames.indices { m.frames[n].sensorShift = [.init(time: 0, value: SIMD3())] }
            let a = GyroAdvice(m)
            XCTAssertEqual(a.answer, .notRecommended, what); XCTAssertEqual(a.reason, .stoodStill, what); XCTAssertEqual(a.use, .none, what)
        }
    }

    func testLensWithoutFocalAsksForIt() {
        var m = hand()
        for n in m.frames.indices { m.frames[n].focal = nil }
        let a = GyroAdvice(m)
        XCTAssertEqual(a.answer, .recommended); XCTAssertTrue(a.needsFocal); XCTAssertNotNil(a.next(.czech))
        let known = GyroAdvice(m, focal: 9)
        XCTAssertFalse(known.needsFocal); XCTAssertNil(known.next(.english))
    }

    func testOtherVideosAreNotAnError() throws {
        let file = try movie(frames: 2) { _ in Packet.camera() }
        defer { try? FileManager.default.removeItem(at: file) }
        let a = try GyroAdvice.of(file)
        XCTAssertEqual(a.answer, .impossible); XCTAssertEqual(a.reason, .noGyro); XCTAssertEqual(a.use, .picture); XCTAssertEqual(a.lens, .unknown)
    }

    /// One degree up and down is 0.7 degree of root mean square, and nearly all of it is faster than a second.
    func testPredictedShake() {
        let m = hand(), f = m.focalPixels(m.frames[0], focal: 50).x
        XCTAssertEqual(CameraPath(m).shake() * 3840, f * .pi / 180 / 2.squareRoot(), accuracy: f * .pi / 180 * 0.08)
    }

    func testSentencesAreShortAndPlain() {
        var a = GyroAdvice(hand())
        for reason in [GyroAdvice.Reason.everythingRecorded, .sensorRecorded, .lensRecorded, .lensSilent, .sensorSilent, .noGyro, .stoodStill] {
            a.reason = reason
            for text in [a.why(.czech), a.why(.english)] {
                XCTAssertLessThan(text.count, 85); XCTAssertTrue(text.hasSuffix("."))
                XCTAssertFalse(text.contains("\u{2014}") || text.contains("\u{2013}"))
            }
        }
    }
}

// MARK: - Making a file

private func be<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.bigEndian) { Array($0) } }
private func tagged(_ tag: UInt16, _ body: [UInt8]) -> [UInt8] { be(tag) + be(UInt16(body.count)) + body }
private func box(_ kind: String, _ body: [UInt8]) -> [UInt8] { be(UInt32(body.count + 8)) + Array(kind.utf8) + body }

private struct Packet {
    private var bytes = be(UInt16(0x001C)) + [UInt8](repeating: 0, count: 26)
    var data: Data { Data(bytes) }
    mutating func add(_ tag: UInt16, _ body: [UInt8]) { bytes += tagged(tag, body) }

    static func camera(focal: Double? = 50) -> Packet {
        var p = Packet()
        p.add(0xE405, be(UInt16(6192)) + be(UInt16(4128)))
        p.add(0xE406, be(Int32(1_000_000_000)))
        p.add(0xE407, be(UInt16(3700)) + be(UInt16(3700)))
        p.add(0xE40B, be(Int32(1_000_000)))
        p.add(0xE40C, be(Int32(40_746)))
        p.add(0xE40D, be(Int32(8000)))
        p.add(0xE40E, be(Int32(15_830)))
        if let focal { p.add(0xE410, be(Int32(0)) + be(Int32(0)) + be(Int32(focal * 1_000_000))) }
        p.add(0xE435, be(Int32(2000)))
        p.add(0xE436, be(Int32(1_000_000)))
        p.add(0xE437, be(Int32(-3000)))
        p.add(0xE439, be(Float(65.5).bitPattern))
        p.add(0xE43A, be(UInt16(0x420)))
        return p
    }
}

private func movie(frames: Int, _ packet: (Int) -> Packet) throws -> URL {
    func track(_ handler: String, _ format: String, sizes: [Int], at offset: Int) -> [UInt8] {
        let stbl = box("stsd", be(UInt32(0)) + be(UInt32(1)) + box(format, [UInt8](repeating: 0, count: 8)))
            + box("stts", be(UInt32(0)) + be(UInt32(1)) + be(UInt32(sizes.count)) + be(UInt32(1000)))
            + box("stsc", be(UInt32(0)) + be(UInt32(1)) + be(UInt32(1)) + be(UInt32(sizes.count)) + be(UInt32(1)))
            + box("stsz", be(UInt32(0)) + be(UInt32(0)) + be(UInt32(sizes.count)) + sizes.flatMap { be(UInt32($0)) })
            + box("stco", be(UInt32(0)) + be(UInt32(1)) + be(UInt32(offset)))
        return box("trak", box("tkhd", [UInt8](repeating: 0, count: 76) + be(UInt32(3840 << 16)) + be(UInt32(2160 << 16)))
            + box("mdia", box("mdhd", [UInt8](repeating: 0, count: 12) + be(UInt32(25_000)) + [UInt8](repeating: 0, count: 8))
                + box("hdlr", [UInt8](repeating: 0, count: 8) + Array(handler.utf8) + [UInt8](repeating: 0, count: 12))
                + box("minf", box("stbl", stbl))))
    }
    let packets = (0..<frames).map { Array(packet($0).data) }
    let media = box("mdat", packets.flatMap { $0 })
    let index = box("moov", track("vide", "hvc1", sizes: packets.map { _ in 1 }, at: 8) + track("meta", "rtmd", sizes: packets.map(\.count), at: 8))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
    try Data(media + index).write(to: url)
    return url
}
