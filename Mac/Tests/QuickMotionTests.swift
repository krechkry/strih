import AVFoundation
import CoreImage
import XCTest
@testable import Bombocut

/// The light motion blur and in-between frames of a preview that moves (`QuickMotion`), and that nothing else gets them.
@MainActor
final class QuickMotionTests: XCTestCase {
    private let W = 960, H = 540
    override func tearDown() async throws {
        HeavyFX.shared.setPlaying(false)
        SmoothFrames.shared.ready = nil
        _ = SmoothFrames.shared.tookQuick()
    }

    /// A picture with detail everywhere, moved by (x, y) pixels, and a square on it that moves by itself.
    private func scene(_ x: Double, _ y: Double = 0, square: Double = 0) -> CIImage {
        let r = CGRect(x: 0, y: 0, width: W, height: H)
        let spots = CIFilter(name: "CIRandomGenerator")!.outputImage!.transformed(by: CGAffineTransform(scaleX: 14, y: 14))
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            .transformed(by: CGAffineTransform(translationX: x - 300, y: y - 300))
        let box = CIImage(color: CIColor(red: 0.9, green: 0.7, blue: 0.1)).cropped(to: CGRect(x: 380 + square, y: 180, width: 180, height: 180))
        return box.composited(over: spots).cropped(to: r)
    }
    private let ctx = CIContext(options: [.workingColorSpace: FrameCompositor.videoSpace, .cacheIntermediates: false])
    private func buffer(_ i: CIImage, _ kind: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, W, H, kind, [kCVPixelBufferIOSurfacePropertiesKey: [String: Int](), kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b)
        ctx.render(i, to: b!, bounds: CGRect(x: 0, y: 0, width: W, height: H), colorSpace: FrameCompositor.videoSpace)
        return b!
    }
    private func bytes(_ i: CIImage) -> [UInt8] {
        var d = [UInt8](repeating: 0, count: W * H * 4)
        ctx.render(i, toBitmap: &d, rowBytes: W * 4, bounds: CGRect(x: 0, y: 0, width: W, height: H), format: .BGRA8, colorSpace: FrameCompositor.videoSpace)
        return d
    }
    /// The average difference away from the edges, where nobody knows what came in from outside.
    private func off(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var s = 0, n = 0
        for y in 60..<H - 60 { for x in 100..<W - 100 { for c in 0..<3 { let k = (y * W + x) * 4 + c; s += abs(Int(a[k]) - Int(b[k])); n += 1 } } }
        return Double(s) / Double(n)
    }
    private var whole: CGSize { CGSize(width: W, height: H) }
    /// What a shutter open for `part` of the way to the next frame and as much back sees: the picture at many moments.
    private func exposed(_ part: Double, _ at: (Double) -> CIImage) -> [UInt8] {
        let n = 24
        var sum = [UInt16](repeating: 0, count: W * H * 4)
        for k in 0..<n {
            let one = bytes(at((Double(k) + 0.5) / Double(n) * 2 * part - part))
            for i in 0..<one.count { sum[i] &+= UInt16(one[i]) }
        }
        return sum.map { UInt8($0 / UInt16(n)) }
    }

    func testBlurIsTheRealOne() throws {
        let q = try XCTUnwrap(QuickMotion.shared)
        let at: (Double) -> CIImage = { self.scene(26 * $0, 9 * $0, square: -34 * $0) }
        let frames = [-1.0, 0, 1].map { buffer(at($0)) }
        for strength in [0.4, 1.0] {
            let real = exposed(strength * Double(QuickMotion.shutter), at)
            let quick = try XCTUnwrap(q.blur(cur: frames[1], prev: frames[0], next: frames[2], strength: strength, work: whole))
            let d = off(bytes(quick), real), sharp = off(bytes(at(0)), real)
            print(String(format: "quick blur %.1f: off by %.2f, the sharp frame by %.2f", strength, d, sharp))
            XCTAssertLessThan(d, sharp * 0.4)
            // one side known: the other is taken for the same
            let one = try XCTUnwrap(q.blur(cur: frames[1], prev: nil, next: frames[2], strength: strength, work: whole))
            XCTAssertLessThan(off(bytes(one), real), sharp * 0.4)
        }
    }

    func testBetweenIsTheRealOne() throws {
        let q = try XCTUnwrap(QuickMotion.shared), at: (Double) -> CIImage = { self.scene(40 * $0, square: 12 * $0) }
        let a = buffer(at(0)), b = buffer(at(1))
        for p in [0.25, 0.5, 0.8] {
            let i = try XCTUnwrap(q.between(cur: a, next: b, phase: p, work: whole)), real = bytes(at(p))
            XCTAssertLessThan(off(bytes(i), real), off(bytes(SmoothFrames.blend(a, b, p)), real) * 0.35, "\(p)")
        }
    }

    func testWhatStandsStaysSharp() throws {
        let q = try XCTUnwrap(QuickMotion.shared), still = scene(0), a = buffer(still), b = buffer(still)
        let i = try XCTUnwrap(q.blur(cur: a, prev: b, next: b, strength: 1, work: whole))
        // (against the frame itself: how a drawn picture gets into a frame differs from Mac to Mac)
        let frame = bytes(CIImage(cvPixelBuffer: a, options: [.colorSpace: FrameCompositor.videoSpace])), d = off(bytes(i), frame)
        // (after the tests before this one a slow Mac draws it smaller and back, so a little softer: `QuickMotion.sizes`)
        XCTAssertLessThan(d, i.pixelBuffer == nil ? 3 : 0.05, "the frame itself is \(off(frame, bytes(still))) off what was drawn")
        // half floats, as log footage comes
        let c = buffer(still, kCVPixelFormatType_64RGBAHalf)
        XCTAssertNotNil(q.blur(cur: c, prev: c, next: c, strength: 1, work: whole))
        // a kind it doesn't know is the engine's
        XCTAssertNil(q.blur(cur: buffer(still, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), prev: a, next: b, strength: 1, work: whole))
    }

    func testPictureIsAsBigAsTheFootage() throws {
        let q = try XCTUnwrap(QuickMotion.shared), a = buffer(scene(0)), b = buffer(scene(20))
        let i = try XCTUnwrap(q.blur(cur: a, prev: nil, next: b, strength: 0.5, work: CGSize(width: 480, height: 270)))
        XCTAssertEqual(i.extent.width, 960, accuracy: 0.5)
        XCTAssertEqual(i.extent.height, 540, accuracy: 0.5)
    }

    func testSmallerWhenItTakesTooLong() {
        XCTAssertEqual(QuickMotion.next(0, 20, 3), 0, "a few slow ones say nothing")
        XCTAssertEqual(QuickMotion.next(0, 20, 8), 1)
        XCTAssertEqual(QuickMotion.next(2, 20, 8), 2)
        XCTAssertEqual(QuickMotion.next(1, 5, 80), 1)
        XCTAssertEqual(QuickMotion.next(1, 1, 8), 0)
        XCTAssertEqual(QuickMotion.next(0, 1, 8), 0)
    }

    func testMasksArePlayedLater() {
        XCTAssertEqual([5, 26, 47].map { HeavyFX.maskReuse(ms: $0) }, [0, 1, 2])
        let fx = HeavyFX(), mask = CIImage(color: .white)
        var found = 0
        func frames(_ n: Int, from: Int, preview: Bool = true) {
            for k in from..<from + n { _ = fx.playingMask("clip", at: Double(k) / 30, preview: preview) { found += 1; usleep(25_000); return mask } }
        }
        frames(4, from: 0)
        XCTAssertEqual(found, 4, "paused: every frame")
        fx.setPlaying(true)
        found = 0
        frames(11, from: 10)   // (the first one tells how long it takes)
        XCTAssertLessThan(found, 8)
        XCTAssertGreaterThan(found, 3)
        found = 0
        frames(4, from: 40, preview: false)
        XCTAssertEqual(found, 4, "the export")
    }

    // MARK: Who gets it

    private func draw(_ change: (inout Clip) -> Void, preview: Bool) async throws {
        var c = try await Drawn.clip()
        change(&c)
        var p = Project(name: "Q")
        p.clips = [c]
        PlaybackBench.show(p)
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 25, preview: preview)
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.videoComposition
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        for t in [1.02, 1.1] { _ = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
    }

    /// Playing never waits for Apple's engine. The export never gets anything but the engine, even while something plays.
    func testPlayingIsQuickTheExportIsNot() async throws {
        try XCTSkipUnless(SmoothFrames.hasQuick, "no engine here: the preview blends frames as the export does")
        let cases: [(String, (inout Clip) -> Void)] = [
            ("motion blur", { $0.motionBlurOn = true; $0.motionBlur = 0.5 }),
            ("slow shutter", { $0.fxs = [ClipFX.factory(.slowShutter)] }),
            ("smooth slow motion", { $0.speed = 0.3; $0.smoothSlowMo = true }),
        ]
        for (name, change) in cases {
            HeavyFX.shared.setPlaying(true)
            _ = SmoothFrames.shared.tookQuick()
            try await draw(change, preview: false)
            XCTAssertFalse(SmoothFrames.shared.tookQuick(), "the export: \(name)")
            try await draw(change, preview: true)
            XCTAssertTrue(SmoothFrames.shared.tookQuick(), name)
            XCTAssertFalse(SmoothFrames.shared.tookQuick(), "told once")
            // paused, nobody waits for a later picture: the exact one right away
            HeavyFX.shared.setPlaying(false)
            try await draw(change, preview: true)
            XCTAssertFalse(SmoothFrames.shared.tookQuick(), "paused: \(name)")
        }
    }

    /// Without Apple's engine nothing is quick, playing or not: what plays is what the export makes.
    func testWithoutTheEngineItIsTheExportsPicture() async throws {
        try XCTSkipIf(SmoothFrames.hasQuick, "the engine is here")
        HeavyFX.shared.setPlaying(true)
        _ = SmoothFrames.shared.tookQuick()
        try await draw({ $0.motionBlurOn = true; $0.motionBlur = 0.5 }, preview: true)
        XCTAssertFalse(SmoothFrames.shared.tookQuick())
    }

    /// The window: a paused picture is there at once, and it is told when the exact one can be drawn.
    func testPausedPictureComesTwice() async throws {
        try XCTSkipUnless(SmoothFrames.hasQuick, "no engine here: there is no other picture to wait for")
        let told = expectation(description: "the engine runs")
        told.assertForOverFulfill = false
        SmoothFrames.shared.ready = { told.fulfill() }
        _ = SmoothFrames.shared.tookQuick()
        // (a size no other test asks the engine for)
        let work = CGSize(width: 402, height: 226), a = buffer(scene(0)), b = buffer(scene(20))
        func one() async { await withCheckedContinuation { c in SmoothFrames.shared.motionBlur(cur: a, prev: nil, next: b, strength: 0.5, time: .zero, work: work, preview: true) { _ in c.resume() } } }
        await one()
        XCTAssertTrue(SmoothFrames.shared.tookQuick())
        await fulfillment(of: [told], timeout: 60)
        await one()
        XCTAssertFalse(SmoothFrames.shared.tookQuick(), "now it is the exact one")
    }
}
