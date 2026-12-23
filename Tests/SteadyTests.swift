import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// The new stabilizer (iOS 1.6 01): its math, the camera's new path, measuring from the picture, drawing, and how it is
/// kept in a project. Made-up footage only.
final class SteadyTests: XCTestCase {
    private var made: [String] = []

    override func tearDown() {
        for f in made { try? FileManager.default.removeItem(at: Paths.mediaURL(f)) }
        made = []
    }

    /// The same "random" numbers every time (-1...1).
    private struct Dice {
        var s: UInt64 = 88172645463325252
        mutating func roll() -> Double {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            return Double(s % 2_000_001) / 1_000_000 - 1
        }
    }

    /// Eight strengths for frame i of a hand-held shot: a few quick swings on top of a slow move.
    private func shake(_ n: Int, fps: Double = 30, size: Double = 1, pan: Double = 0) -> [StabVec] {
        var dice = Dice()
        // in small typed steps: the older compiler on GitHub gives up on it in one go
        var ways: [[(f: Double, p: Double, a: Double)]] = []
        for j in 0..<8 {
            let big: Double = j < 3 ? 0.012 : 0.0015
            var way: [(f: Double, p: Double, a: Double)] = []
            for k in 0..<4 {
                let slow: Double = 1.2 + 1.9 * Double(k)
                let f: Double = slow + dice.roll() * 0.5
                let p: Double = dice.roll() * 3
                way.append((f: f, p: p, a: big / Double(k + 1)))
            }
            ways.append(way)
        }
        func at(_ t: Double) -> StabVec {
            var v = StabVec()
            for j in 0..<8 {
                for w in ways[j] {
                    let turn: Double = 2 * Double.pi * w.f * t + w.p
                    v[j] += size * w.a * sin(turn)
                }
            }
            v[0] += pan * t
            return v
        }
        return (0..<n).map { i in i == 0 ? StabVec() : at(Double(i) / fps).minus(at(Double(i - 1) / fps)) }
    }

    private func motion(_ moves: [StabVec], fps: Double = 30, aspect: Double = 16.0 / 9, cuts: [Int] = [], readout: [Double] = [0, 0]) -> StabMotion {
        StabMotion(aspect: aspect, t: moves.indices.map { Double($0) / fps }, moves: moves, sure: moves.map { _ in 1 }, cuts: cuts, readout: readout)
    }

    /// Average second difference of where the middle and two corners of the picture go (what the eye sees as shake).
    private func jerk(_ moves: [StabVec], _ c: SteadyCurve?, aspect: Double = 16.0 / 9) -> Double {
        let basis = StabBasis(aspect: aspect)
        var sum = 0.0, count = 0.0
        for start in [(0.0, 0.0), (0.4, 0.25), (-0.5, -0.3)] {
            // a point of the scene followed for a while
            for from in stride(from: 1, to: moves.count - 20, by: 20) {
                var p = start, seen: [(x: Double, y: Double)] = []
                for i in from..<(from + 20) {
                    if i > from { p = basis.move(moves[i]).apply(p.0, p.1) }
                    seen.append(c.map { $0.warp(at: $0.t[i] + 0.001).target(p.0, p.1) } ?? (p.0, p.1))
                }
                for i in 2..<seen.count {
                    let ax: Double = seen[i].x - 2 * seen[i - 1].x + seen[i - 2].x
                    let ay: Double = seen[i].y - 2 * seen[i - 1].y + seen[i - 2].y
                    sum += pow(ax, 2) + pow(ay, 2)
                    count += 1
                }
            }
        }
        return (sum / count).squareRoot()
    }

    // MARK: Math

    func testMovesAndStrengthsGoBothWays() {
        var dice = Dice()
        for aspect in [16.0 / 9, 9.0 / 16, 1, 2.39] {
            for lens in [0.0, 0.7] {
                let b = StabBasis(aspect: aspect, lens: lens)
                for _ in 0..<20 {
                    var v = StabVec()
                    for j in 0..<8 { v[j] = dice.roll() * (j < 4 ? 0.2 : 0.03) }
                    let back = b.strengths(ofMove: b.move(v))
                    for j in 0..<8 { XCTAssertEqual(back[j], v[j], accuracy: 1e-9) }
                    // the plain sum of the ways is the move, as long as it is small
                    let small = b.move(v.times(0.001)).apply(0.3, -0.2), sum = b.shift(v.times(0.001), 0.3, -0.2)
                    XCTAssertEqual(small.x - 0.3, sum.x, accuracy: 1e-6)
                    XCTAssertEqual(small.y + 0.2, sum.y, accuracy: 1e-6)
                }
            }
        }
    }

    func testWarpGoesThereAndBack() {
        let b = StabBasis(aspect: 16.0 / 9)
        var f = SteadyFrame()
        f.c = StabVec([0.03, -0.02, 0.02, 0.01, 0.002, -0.003, 0.004, 0.005])
        f.zoom = 1.12
        f.speed = StabVec([0.6, -0.4, 0.3, 0.1])
        f.bend = StabVec([4, 6, -3, 0])
        for r in [(x: 0.0, y: 0.0), (x: 0.0, y: -0.016), (x: 0.01, y: 0.0)] {
            let w = SteadyWarp(basis: b, camera: b, frame: f, readout: r)
            for (x, y) in [(0.0, 0.0), (0.7, 0.4), (-0.8, 0.3), (0.5, -0.45)] {
                let p = w.source(x, y), q = w.target(p.x, p.y)
                XCTAssertEqual(q.x, x, accuracy: 2e-4)
                XCTAssertEqual(q.y, y, accuracy: 2e-4)
            }
            // the same on a stretched picture
            let s = w.stretched(1.5), a = s.source(0.6, 0.2), c = w.source(0.4, 0.2)
            XCTAssertEqual(a.x, c.x * 1.5, accuracy: 1e-9)
            XCTAssertEqual(a.y, c.y, accuracy: 1e-9)
            // and boxes on the screen are close to it
            let size = CGSize(width: 1600, height: 900)
            for p in [CGPoint(x: 800, y: 450), CGPoint(x: 300, y: 200), CGPoint(x: 1500, y: 800)] {
                let q = p.applying(w.plain(size)), e = w.moved(p, size)
                XCTAssertLessThan(hypot(q.x - e.x, q.y - e.y), 14, "\(p)")
            }
        }
    }

    // MARK: The new path

    func testTakesOutTheShakeAndNeverShowsTheEdge() throws {
        for (aspect, size, pan) in [(16.0 / 9, 1.0, 0.0), (9.0 / 16, 1.0, 0.0), (16.0 / 9, 1.0, 0.25), (16.0 / 9, 4.0, 0.0)] {
            let moves = shake(240, size: size, pan: pan)
            let m = motion(moves, aspect: aspect, readout: [0, -0.012])
            for way in StabWay.allCases where way != .subject {
                for moving in [false, true] {
                    var set = SteadySettings(way: way)
                    set.movingZoom = moving
                    let c = try XCTUnwrap(m.curve(set))
                    let name = "\(way) aspect \(aspect) shake \(size) pan \(pan) moving \(moving)"
                    XCTAssertLessThanOrEqual(c.zoom, 1 + set.maxZoom + 0.021, name)
                    var worst = 0.0
                    for i in c.frames.indices {
                        let w = c.warp(at: c.t[i])
                        for (x, y) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0), (0.0, 1.0), (1.0, 0.0)] {
                            let p = w.source(x * aspect / 2, y / 2)
                            worst = max(worst, abs(p.x) - aspect / 2, abs(p.y) - 0.5)
                        }
                    }
                    XCTAssertLessThan(worst, 0.004, "no edge shows: \(name)")
                    if way != .shift && way != .flat {
                        XCTAssertLessThan(jerk(moves, c, aspect: aspect), jerk(moves, nil, aspect: aspect) * (size > 2 ? 0.35 : 0.12), name)
                    }
                }
            }
        }
    }

    func testSlidersDoWhatTheySay() throws {
        let moves = shake(240), m = motion(moves)
        func zoom(_ change: (inout SteadySettings) -> Void) throws -> SteadyCurve {
            var s = SteadySettings(way: .perspective)
            change(&s)
            return try XCTUnwrap(m.curve(s))
        }
        // no power: the picture as it was
        let off = try zoom { $0.power = 0 }
        XCTAssertEqual(off.zoom, 1, accuracy: 1e-6)
        XCTAssertTrue(off.frames.allSatisfy { $0.c.size < 1e-9 })
        let half = try zoom { $0.power = 0.5 }, full = try zoom { _ in }
        XCTAssertEqual(half.frames[100].c.size, full.frames[100].c.size / 2, accuracy: 1e-9)
        XCTAssertLessThan(half.zoom, full.zoom)
        // less room: less zoom, more shake left
        let tight = try zoom { $0.maxZoom = 0.03 }
        XCTAssertLessThanOrEqual(tight.zoom, 1.051)
        XCTAssertGreaterThan(jerk(moves, tight), jerk(moves, full))
        // and it says so: the shake didn't fit
        XCTAssertFalse(full.isShort, "\(full.pressed)")
        XCTAssertTrue(tight.isShort, "\(tight.pressed)")
        // a moving zoom is never bigger than the constant one
        let moving = try zoom { $0.movingZoom = true }
        XCTAssertTrue(moving.frames.allSatisfy { $0.zoom <= full.zoom + 0.002 })
        XCTAssertLessThan(moving.frames.reduce(0) { $0 + $1.zoom }, full.frames.reduce(0) { $0 + $1.zoom })
        // only shift: nothing turns or leans
        let shift = try zoom { $0.way = .shift }
        XCTAssertTrue(shift.frames.allSatisfy { f in (2..<8).allSatisfy { f.c[$0] == 0 } })
        let flat = try zoom { $0.way = .flat }
        XCTAssertTrue(flat.frames.allSatisfy { f in (4..<8).allSatisfy { f.c[$0] == 0 } })
    }

    func testTripodStandsStill() throws {
        let moves = shake(200, size: 0.6), m = motion(moves)
        let c = try XCTUnwrap(m.curve(SteadySettings(way: .tripod)))
        // a corner of the scene stays where it was
        let basis = StabBasis(aspect: 16.0 / 9)
        var p = (x: 0.5, y: 0.3), first: (x: Double, y: Double)?
        for i in moves.indices {
            p = basis.move(moves[i]).apply(p.x, p.y)
            let q = c.warp(at: c.t[i]).target(p.x, p.y)
            if let f = first {
                XCTAssertEqual(q.x, f.x, accuracy: 0.003)
                XCTAssertEqual(q.y, f.y, accuracy: 0.003)
            } else { first = q }
        }
    }

    /// An intended pan stays a pan: it ends up where the camera did.
    func testPanStays() throws {
        let moves = shake(300, size: 0.7, pan: 0.3), m = motion(moves)
        let c = try XCTUnwrap(m.curve(SteadySettings(way: .auto)))
        XCTAssertEqual(c.way, .perspective)
        XCTAssertLessThan(c.frames.map { abs($0.c[0]) }.max() ?? 1, 0.19, "it went three picture heights, the correction only a bit off it")
    }

    func testNothingCrossesACut() throws {
        var moves = shake(200)
        moves[100] = StabVec([0.4, 0.3, 0.2])   // whatever was "measured" across the cut
        let m = motion(moves, cuts: [100]), c = try XCTUnwrap(m.curve(SteadySettings()))
        let left = motion(Array(moves[..<100])), alone = try XCTUnwrap(left.curve(SteadySettings(way: c.way)))
        for i in 0..<100 { XCTAssertLessThan(c.frames[i].c.minus(alone.frames[i].c).size, 1e-3) }
    }

    func testCountsAFrameKeptTwiceOnce() throws {
        // 30 frames a second, each in the file twice
        let real = shake(150), readout = -0.016
        var moves: [StabVec] = []
        for v in real { moves.append(v); moves.append(StabVec()) }
        let n = moves.count, t = (0..<n).map { Double($0) / 60 }
        let twice = StabMotion.speeds(moves, t: t, shots: [0..<n]).speed
        let once = StabMotion.speeds(real, t: (0..<150).map { Double($0) / 30 }, shots: [0..<150]).speed
        for i in 10..<140 {
            XCTAssertLessThan(twice[i * 2].minus(once[i]).size, 0.02 * max(0.05, once[i].size), "\(i)")
            XCTAssertLessThan(twice[i * 2 + 1].minus(twice[i * 2]).size, 1e-12)
        }
        XCTAssertFalse(StabMotion.repeated(real, [0..<150]).contains(true), "an ordinary clip has none")
        let c = try XCTUnwrap(motion(moves, fps: 60, readout: [0, readout]).curve(SteadySettings(way: .perspective)))
        XCTAssertLessThanOrEqual(c.zoom, 1.27)
    }

    func testBrokenRecordsAreHarmless() {
        let good = motion(shake(30))
        var m = good
        m.moves = "zzz"
        XCTAssertFalse(m.readable)
        XCTAssertNil(m.curve(SteadySettings()))
        m = good
        m.times = String(m.times.dropLast(8))
        XCTAssertFalse(m.readable)
        XCTAssertTrue(good.readable)
        // a nonsense number somewhere in it
        var wild = shake(40)
        wild[20] = StabVec([.nan, .infinity, 0, 0, 0, 0, 0, 0])
        let c = motion(wild).curve(SteadySettings())
        XCTAssertTrue(c?.frames.allSatisfy { $0.zoom.isFinite && $0.c.array.allSatisfy(\.isFinite) } ?? false)
        // still, or hardly any frames
        XCTAssertEqual(motion([StabVec](repeating: StabVec(), count: 60)).curve(SteadySettings())?.zoom ?? 0, 1, accuracy: 0.001)
        XCTAssertNil(motion(shake(2)).curve(SteadySettings()))
    }

    // MARK: Drawing

    /// The graphics chip puts every point where the math says.
    func testDrawsWhatTheMathSays() throws {
        let size = CGSize(width: 320, height: 180), b = StabBasis(aspect: 16.0 / 9)
        // a picture whose colors tell where in it they are
        let frame = CGRect(origin: .zero, size: size)
        func ramp(_ to: CGPoint, _ c: CIColor) -> CIImage {
            CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(cgPoint: to),
                                                            "inputColor0": CIColor.black, "inputColor1": c])!.outputImage!.cropped(to: frame)
        }
        let img = ramp(CGPoint(x: size.width, y: 0), CIColor(red: 1, green: 0, blue: 0))
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: ramp(CGPoint(x: 0, y: size.height), CIColor(red: 0, green: 1, blue: 0))])
        var f = SteadyFrame()
        f.c = StabVec([0.02, -0.015, 0.02, 0.01, 0.003, -0.002, 0.006, 0.004])
        f.zoom = 1.2
        f.speed = StabVec([0.8, -0.5, 0.4, 0.1])
        f.bend = StabVec([5, 8, -4, 0])
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBAf])
        for r in [(x: 0.0, y: 0.0), (x: 0.0, y: -0.02)] {
            let w = SteadyWarp(basis: b, camera: b, frame: f, readout: r)
            let out = SteadyRenderer.render(img, w, size: size)
            XCTAssertEqual(out.extent, frame)
            var px = [Float](repeating: 0, count: 320 * 180 * 4)
            ctx.render(out, toBitmap: &px, rowBytes: 320 * 16, bounds: frame, format: .RGBAf, colorSpace: nil)
            for (x, y) in [(20, 20), (160, 90), (300, 30), (40, 160), (290, 150)] {
                // (row 0 of the bitmap is the top)
                let i = ((179 - y) * 320 + x) * 4
                let sx: Double = (Double(x) + 0.5 - 160) / 180, sy: Double = (Double(y) + 0.5 - 90) / 180
                let p = w.source(sx, sy)
                XCTAssertEqual(Double(px[i]) * 320, p.x * 180 + 160, accuracy: 0.25, "\(x), \(y)")
                XCTAssertEqual(Double(px[i + 1]) * 180, p.y * 180 + 90, accuracy: 0.25, "\(x), \(y)")
                XCTAssertEqual(px[i + 3], 1, accuracy: 0.001)
            }
        }
    }

    // MARK: In a project

    func testOlderRecordsStayAsTheyWere() throws {
        let json = #"{"strength":0.5,"mode":"smooth","maxZoom":0.15,"path":[{"t":0,"x":0.01,"y":0,"a":0,"z":0},{"t":0.033,"x":0.02,"y":0.01,"a":0,"z":0},{"t":0.066,"x":0,"y":0,"a":0,"z":0}]}"#
        let s = try JSONDecoder().decode(Stabilization.self, from: Data(json.utf8))
        XCTAssertFalse(s.isNew)
        let c = try XCTUnwrap(s.curve())
        XCTAssertNil(c.steady)
        XCTAssertNil(c.pose(at: 0.03).warp)
        let again = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        for key in ["motion", "way", "power", "movingZoom", "fixWobble"] { XCTAssertFalse(again.contains(key), key) }
    }

    func testRecordForOlderVersions() throws {
        let moves = shake(240, fps: 60), m = motion(moves, fps: 60)
        var s = Stabilization(m)
        XCTAssertTrue(s.isNew)
        XCTAssertEqual(s.steady, SteadySettings())
        // the path they read: at most 30 a second, the whole length, and it takes the shake out the old way
        XCTAssertLessThanOrEqual(s.path.count, 122)
        XCTAssertEqual(s.path.first?.t, 0)
        XCTAssertEqual(s.path.last?.t ?? 0, 239.0 / 60, accuracy: 1e-9)
        var old = s
        old.motion = nil
        let pose = try XCTUnwrap(old.curve()).pose(at: 1)
        XCTAssertNil(pose.warp)
        XCTAssertGreaterThan(pose.crop, 1)
        // the measured shift of the picture's middle, put back
        let p = StabBasis(aspect: 16.0 / 9).move(moves[1]).apply(0, 0), q = StabBasis(aspect: 16.0 / 9).move(moves[2]).apply(0, 0)
        XCTAssertEqual(s.path[1].x, -(p.x + q.x) * 9 / 16, accuracy: 1e-4)
        XCTAssertEqual(s.path[1].y, -(p.y + q.y), accuracy: 1e-4)
        // tripod is their Locked
        s.steady.way = .tripod
        XCTAssertEqual(s.mode, .locked)
        s.steady = SteadySettings(way: .flat, power: 0.7, calm: 0.3, maxZoom: 0.4, movingZoom: true, fixWobble: false)
        XCTAssertEqual(s.mode, .smooth)
        XCTAssertEqual(s.strength, 0.3)
        let back = try JSONDecoder().decode(Stabilization.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(back.steady.way, .flat)
        // analyzed again: the settings stay
        XCTAssertEqual(Stabilization(m, like: s).steady, s.steady)
        // from an older analysis only what means the same
        old.mode = .locked
        old.maxZoom = 0.3
        XCTAssertEqual(Stabilization(m, like: old).steady, SteadySettings(way: .tripod, maxZoom: 0.3))
    }

    func testStackTimeMovesTheRecordAlong() throws {
        let m = motion(shake(200))
        var s = ClipStack(clipIDs: [])
        s.stabilization = Stabilization(m)
        let before = try XCTUnwrap(s.stabilization?.curve())
        s.shiftTime(-1.5)
        let after = try XCTUnwrap(s.stabilization?.curve())
        XCTAssertEqual(before.pose(at: 3), after.pose(at: 1.5))
        XCTAssertTrue(before.steady === after.steady, "nothing is worked out again")
        s.scaleTime(2)
        XCTAssertEqual(before.pose(at: 3.0001), try XCTUnwrap(s.stabilization?.curve()).pose(at: 3.0002))
    }

    func testAskingTwiceWorksOnce() throws {
        let m = motion(shake(300)), set = SteadySettings()
        let a = SteadyJob.of(m, set), b = SteadyJob.of(motion(shake(300)), set)
        XCTAssertTrue(a === b)
        XCTAssertNotNil(a.curve)
        XCTAssertNotNil(a.ready)
        XCTAssertFalse(a === SteadyJob.of(m, SteadySettings(calm: 0.1)))
        // many at once from many places
        let jobs = (0..<20).map { SteadyJob.of(m, SteadySettings(calm: Double($0) / 40)) }
        DispatchQueue.concurrentPerform(iterations: 60) { i in XCTAssertNotNil(jobs[i % 20].curve) }
    }

    // MARK: Real frames

    /// A movie whose frames are drawn by `draw` (frame number, BGRA bytes, bytes in a row).
    private func movie(_ n: Int, _ w: Int, _ h: Int, step: CMTime, turned: Bool = false, draw: (Int, UnsafeMutablePointer<UInt8>, Int) -> Void) async throws -> String {
        let name = "steady-test-\(UUID().uuidString).mov"
        made.append(name)
        let writer = try AVAssetWriter(outputURL: Paths.mediaURL(name), fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
        ])
        input.mediaTimeScale = step.timescale
        if turned { input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for k in 0..<n {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &b)
            let px = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(px, [])
            draw(k, CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRow(px))
            CVPixelBufferUnlockBaseAddress(px, [])
            XCTAssertTrue(adaptor.append(px, withPresentationTime: CMTimeMultiply(step, multiplier: Int32(k))))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTimeMultiply(step, multiplier: Int32(n)))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return name
    }

    private func frames(_ p: Project, size: CGSize, fps: Double, each: (Double, CVPixelBuffer) -> Void) async throws {
        // nothing left from another test's project
        LookStore.shared.clear()
        StackStore.shared.update(p)
        CaptionStore.shared.update(p.captionTracks)
        OverlayStore.shared.update(p)
        let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: fps)
        let reader = try AVAssetReader(asset: built.composition)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video), videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        out.videoComposition = built.videoComposition
        reader.add(out)
        XCTAssertTrue(reader.startReading())
        while let sb = out.copyNextSampleBuffer() {
            guard let px = CMSampleBufferGetImageBuffer(sb) else { continue }
            CVPixelBufferLockBaseAddress(px, .readOnly)
            each(sb.presentationTimeStamp.seconds, px)
            CVPixelBufferUnlockBaseAddress(px, .readOnly)
        }
    }

    /// The correction belongs to the very frame that is on screen, whatever the frame rate, the trim and the speed.
    @MainActor
    func testCorrectionAndFrameBelongTogether() async throws {
        for step in [CMTime(value: 1, timescale: 30), CMTime(value: 1001, timescale: 24000), CMTime(value: 1001, timescale: 60000)] {
            let n = 200
            // the frame's number in eight black and white bars
            let file = try await movie(n, 256, 64, step: step) { k, px, row in
                for y in 0..<64 { for x in 0..<256 {
                    let v: UInt8 = (k >> (x / 32)) & 1 == 1 ? 235 : 16
                    for c in 0..<3 { px[y * row + x * 4 + c] = v }
                    px[y * row + x * 4 + 3] = 255
                } }
            }
            let dt = step.seconds, length = dt * Double(n)
            let curve = try XCTUnwrap(StabMotion(aspect: 4, t: (0..<n).map { CMTimeMultiply(step, multiplier: Int32($0)).seconds },
                                                 moves: [StabVec](repeating: StabVec(), count: n), sure: [Double](repeating: 1, count: n),
                                                 cuts: [], readout: [0, 0]).curve(SteadySettings()))
            for (start, speed) in [(0.0, 1.0), (dt * 7, 1), (dt * 7.4, 1), (dt * 13, 0.37), (dt * 5, 1.7), (dt * 11, 0.5)] {
                var p = Project(name: "Steady")
                var c = Clip(mediaFile: file, sourceDuration: length)
                c.aspect = 4
                c.inPoint = start
                c.outPoint = start + 2.2 * speed
                c.speed = speed
                p.clips = [c]
                p.canvas = Canvas(ratioW: 4, ratioH: 1)
                let retime = c.retime
                var wrong: [String] = [], count = 0
                try await frames(p, size: CGSize(width: 256, height: 64), fps: 30) { t, px in
                    let base = CVPixelBufferGetBaseAddress(px)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(px)
                    var k = 0
                    for b in 0..<8 where base[32 * row + (b * 32 + 16) * 4] > 125 { k |= 1 << b }
                    let s = retime.source(atLocal: t), i = curve.index(at: StabCurve.shown(s))
                    count += 1
                    if i != k { wrong.append(String(format: "%.4f s: frame %d, correction %d (%.3f of a frame)", t, k, i, s / dt - Double(k))) }
                }
                XCTAssertGreaterThan(count, 50)
                XCTAssertTrue(wrong.isEmpty, "\(1 / dt) fps from \(start / dt) at \(speed): \(wrong.count) of \(count): \(wrong.prefix(4))")
            }
        }
    }

    /// A hand-held shot of a wall full of detail, `n` frames at 30 a second.
    private func shakyMovie(_ n: Int, turned: Bool = false) async throws -> String {
        let side = 512
        var dice = Dice(), wall = [Float](repeating: 0, count: side * side)
        for (cell, weight) in [(6, 60), (14, 50), (40, 30)] as [(Int, Float)] {
            let g = side / cell + 2, dots = (0..<(g * g)).map { _ in Float(dice.roll()) }
            for y in 0..<side { for x in 0..<side {
                let fx: Float = Float(x) / Float(cell), fy: Float = Float(y) / Float(cell)
                let i = Int(fx), j = Int(fy)
                let u: Float = fx - Float(i), v: Float = fy - Float(j)
                let up = j * g + i, down = up + g
                let a: Float = dots[up] * (1 - u) + dots[up + 1] * u
                let b: Float = dots[down] * (1 - u) + dots[down + 1] * u
                let both: Float = a * (1 - v) + b * v
                wall[y * side + x] += weight * both
            } }
        }
        return try await movie(n, 384, 216, step: CMTime(value: 1, timescale: 30), turned: turned) { k, px, row in
            let t = Double(k) / 30
            let dx: Double = 7 * sin(t * 13) + 4 * sin(t * 23 + 1)
            let dy: Double = 6 * cos(t * 11) + 3 * sin(t * 19)
            let a: Double = 0.012 * sin(t * 9 + 2)
            let c = Float(cos(a)), s = Float(sin(a)), ox = Float(dx) + 256, oy = Float(dy) + 256
            wall.withUnsafeBufferPointer { w in
                for y in 0..<216 { for x in 0..<384 {
                    let u = Float(x - 192), v = Float(y - 108)
                    let X: Float = c * u - s * v + ox, Y: Float = s * u + c * v + oy
                    let i = Int(X), j = Int(Y)
                    let fx: Float = X - Float(i), fy: Float = Y - Float(j)
                    let o = j * side + i
                    let top: Float = w[o] * (1 - fx) + w[o + 1] * fx
                    let low: Float = w[o + side] * (1 - fx) + w[o + side + 1] * fx
                    let q: Float = top * (1 - fy) + low * fy
                    let b = UInt8(min(max(q + 125, 0), 255)), p = px + y * row + x * 4
                    p[0] = b; p[1] = b; p[2] = b; p[3] = 255
                } }
            }
        }
    }

    /// How much the picture of a project shakes: measured from its finished frames.
    private func shake(_ p: Project, size: CGSize) async throws -> Double {
        var plane = SteadyReader.Plane()
        let w = Int(size.width), h = Int(size.height), m = SteadyMeasure(w: w, h: h)
        try await frames(p, size: size, fps: 30) { t, px in
            m.add(t) { _ = plane.load(px, w: w, h: h); plane.write(to: $0, .up) }
        }
        let moves = try XCTUnwrap(m.finish(lines: false).frames).moves
        XCTAssertGreaterThan(moves.count, 60)
        return jerk(moves, nil, aspect: Double(w) / Double(h))
    }

    /// The modes in the panel: on subject and the camera modes take turns, each change is one step back.
    @MainActor
    func testModesInThePanel() throws {
        var p = Project(name: "Modes")
        var c = Clip(mediaFile: "none.mov", sourceDuration: 4)
        c.aspect = 16.0 / 9
        c.stabilization = Stabilization(motion(shake(90)))
        p.clips = [c]
        let model = EditorModel(project: p, store: ProjectStore(persist: false))
        defer { model.tearDown() }
        model.selectedClipID = c.id

        XCTAssertTrue(model.setStabWay(.flat))
        XCTAssertEqual(model.editedStabilization?.way, .flat)
        XCTAssertFalse(model.holdsSubject)
        // nothing tracked yet: the subject is picked on the preview first, nothing changes until then
        XCTAssertFalse(model.setStabWay(.subject))
        XCTAssertTrue(model.stabilizeOnSubject)
        XCTAssertEqual(model.editedStabilization?.way, .flat)
        model.trackPick = false
        model.stabilizeOnSubject = false

        // a tracked clip that follows some other way: on subject holds it in place and fills the canvas
        let samples = (0..<90).map { TrackSample(t: Double($0) / 30, x: 0.4, y: 0.5, w: 0.2, h: 0.3) }
        model.mutateLook { $0.clips[0].tracking = Tracking(samples: samples, mode: .center, smooth: 0.5) }
        XCTAssertTrue(model.setStabWay(.subject))
        XCTAssertTrue(model.holdsSubject)
        XCTAssertEqual(model.editedTracking?.mode, .inPlace)
        XCTAssertNil(model.editedStabilization?.curve(), "the camera's own correction rests")
        // back to the camera: the tracking stays measured, only off
        XCTAssertTrue(model.setStabWay(.auto))
        XCTAssertFalse(model.holdsSubject)
        XCTAssertEqual(model.editedTracking?.mode, .off)
        XCTAssertEqual(model.editedTracking?.samples.count, 90)
        XCTAssertNotNil(model.editedStabilization?.curve())
        model.undo()
        XCTAssertTrue(model.holdsSubject)
        // removing the tracking brings the camera modes back
        model.removeTracking()
        XCTAssertNil(model.editedTracking)
        XCTAssertEqual(model.editedStabilization?.way, .auto)

        // a record from before 1.6 is only switched off and on
        let old = Stabilization(strength: 0.7, path: (0..<60).map { PathSample(t: Double($0) / 30, x: 0.01 * sin(Double($0)), y: 0) }, mode: .locked)
        var use = old
        use.use(.subject)
        XCTAssertNil(use.curve())
        use.use(.auto)
        XCTAssertEqual(use, old)
    }

    /// All of it together: a shaky file is measured, corrected and drawn, as a clip (also a turned one), a Stack and a layer.
    @MainActor
    func testFromAShakyFileToACalmPicture() async throws {
        for turned in [false, true] {
            let file = try await shakyMovie(75, turned: turned)
            var p = Project(name: "Steady")
            var c = Clip(mediaFile: file, sourceDuration: 2.5)
            c.aspect = turned ? 9.0 / 16 : 16.0 / 9
            c.inPoint = 0.1
            c.outPoint = 2.45
            p.clips = [c]
            p.canvas = turned ? Canvas(ratioW: 9, ratioH: 16) : Canvas(ratioW: 16, ratioH: 9)
            let size = turned ? CGSize(width: 216, height: 384) : CGSize(width: 384, height: 216)
            let before = try await shake(p, size: size)
            let start = Date()
            let motion = try await Analyzer.cameraMotion(.file(file), from: c.inPoint, to: c.outPoint, progress: { _ in }, isCancelled: { false })
            print("measured 75 frames in \(Date().timeIntervalSince(start)) s")
            XCTAssertEqual(motion.aspect, c.aspect ?? 0, accuracy: 0.01)
            p.clips[0].stabilization = Stabilization(motion)
            let after = try await shake(p, size: size)
            XCTAssertLessThan(after, before * 0.2, "a clip, turned \(turned)")
            // the older way, from the same record (what 1.5 shows)
            p.clips[0].stabilization?.motion = nil
            let old = try await shake(p, size: size)
            XCTAssertLessThan(old, before * 0.75, "1.5 with the same project, turned \(turned)")
            guard !turned else { continue }

            // in slow motion with made-up frames in between
            for smooth in [false, true] {
                p.clips[0].speed = 0.5
                p.clips[0].smoothSlowMo = smooth
                p.clips[0].stabilization = nil
                let shaky = try await shake(p, size: size)
                p.clips[0].stabilization = Stabilization(motion)
                let calm = try await shake(p, size: size)
                XCTAssertLessThan(calm, shaky * 0.3, "slow motion, frames made up \(smooth)")
            }
            p.clips[0].speed = 1
            p.clips[0].smoothSlowMo = false

            // as a layer over the whole picture
            var layer = Overlay(kind: .video(file: file, sourceDuration: 2.5, inPoint: c.inPoint), start: 0, duration: c.outPoint - c.inPoint)
            layer.aspect = c.aspect
            layer.transform.scale = Double(1 / layer.baseFraction(canvasAspect: 16.0 / 9).width)
            layer.stabilization = Stabilization(motion)
            var over = p
            over.clips[0].stabilization = nil
            over.overlays = [layer]
            let layered = try await shake(over, size: size)
            XCTAssertLessThan(layered, before * 0.2, "a layer")
            OverlayStore.shared.update(Project(name: "none"))

            // a Stack of two pieces of it: measured on the composed picture, on Stack time
            p.clips[0].stabilization = nil
            p.clips[0].outPoint = 1.3
            var second = c
            second.id = UUID()
            second.inPoint = 1.3
            p.clips.append(second)
            var st = ClipStack(clipIDs: p.clips.map(\.id))
            let cuts = [1.2]
            p.stacks = [st]
            let whole = try await Analyzer.cameraMotion(.stack(p, st.id), from: 0, to: 2.35, cuts: cuts, progress: { _ in }, isCancelled: { false })
            XCTAssertEqual(whole.cuts.count, 1)
            XCTAssertEqual(whole.readout, [0, 0])
            st.stabilization = Stabilization(whole)
            p.stacks = [st]
            let stacked = try await shake(p, size: size)
            StackStore.shared.update(Project(name: "none"))
            // (one real jump stays: the two pieces are different shots for the stabilizer)
            XCTAssertLessThan(stacked, before * 0.4, "a Stack")
        }
    }
}
