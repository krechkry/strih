import XCTest
import CoreImage
@testable import Bombocut

/// 1.4 iOS 24: Drop Shadow, Stop Motion and Slow Shutter (EFF-06 to EFF-08).
final class HeldFramesShadowTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// RGBA bytes of `img` over `rect` (row 0 is the top, the highest y).
    private func pixels(_ img: CIImage, _ rect: CGRect) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(rect.width * rect.height) * 4)
        ctx.render(img, toBitmap: &out, rowBytes: Int(rect.width) * 4, bounds: rect, format: .RGBA8, colorSpace: nil)
        return out
    }

    private func alpha(_ px: [UInt8], _ w: Int, _ x: Int, _ y: Int) -> UInt8 { px[(y * w + x) * 4 + 3] }

    // MARK: Saving and old projects

    func testOldAndNewEffectsLoad() throws {
        // an effect saved before 1.4 24 still reads the same
        let old = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"vhs","vhs":{"noise":0.2}}"#.utf8))
        XCTAssertEqual(old.kind, .vhs)
        XCTAssertNil(old.steps)
        XCTAssertNil(old.shadow)
        // the new ones with missing settings fall back to the factory ones
        let sm = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"stopMotion"}"#.utf8))
        XCTAssertEqual(sm.stopMotionSettings, StopMotionFX())
        XCTAssertEqual(sm.steps?.fps, 12)
        XCTAssertEqual(sm.steps?.open, 0)
        let ds = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"dropShadow","shadow":{"angle":90}}"#.utf8))
        XCTAssertEqual(ds.shadowSettings.angle, 90)
        XCTAssertEqual(ds.shadowSettings.color, .black)
        // a clip keeps them
        for kind in [FXKind.dropShadow, .stopMotion, .slowShutter] {
            var c = Clip(mediaFile: "a.mp4", sourceDuration: 5)
            c.fx = ClipFX.factory(kind)
            let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
            XCTAssertEqual(back.fx, c.fx, "\(kind)")
        }
        // an effect this version doesn't know (a newer app) leaves the clip readable, just without it
        let clip = String(decoding: try JSONEncoder().encode(Clip(mediaFile: "a.mp4", sourceDuration: 5)), as: UTF8.self)
        let future = clip.replacingOccurrences(of: "{", with: #"{"fx":{"kind":"hologram"},"#, options: [], range: clip.range(of: "{"))
        let read = try JSONDecoder().decode(Clip.self, from: Data(future.utf8))
        XCTAssertNil(read.fx)
    }

    // MARK: Stop Motion

    func testStopMotionHoldsInStepsOfOneOverFps() {
        let s = FrameSteps(fps: 12)
        // every output frame at 30 fps shows the start of its 1/12 s step
        for n in 0..<90 {
            let t = Double(n) / 30
            let held = s.held(t)
            XCTAssertLessThanOrEqual(held, t + 1e-9)
            XCTAssertLessThan(t - held, 1.0 / 12 + 1e-9)
            XCTAssertEqual((held * 12).rounded(), held * 12, accuracy: 1e-9)
        }
        // a frame right on a step boundary belongs to the new step
        XCTAssertEqual(s.held(0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.index(1.0 / 12), 1)
    }

    /// The keyframes are read at the held moments (steps), but stay as they were: switched off, smooth again.
    func testKeyframesStepButDataStaysFull() {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 5)
        var a = Look(), b = Look()
        a.transform.x = 0
        b.transform.x = 1
        c.sharedKeyframes = [SharedKeyframe(t: 0, look: a, ease: .linear), SharedKeyframe(t: 1, look: b, ease: .linear)]
        let before = c.keyframes
        c.fx = ClipFX.factory(.stopMotion)
        c.fx?.stopMotion?.fps = 6
        let steps = try! XCTUnwrap(c.fx?.steps)
        let state = c.lookState
        let shown = (0..<30).map { n -> Double in
            let t = Double(n) / 30
            return state.look(atSource: Retime(c).source(atLocal: steps.held(t))).transform.x
        }
        // only 6 different positions in that second, each held for 5 frames
        XCTAssertEqual(Set(shown.map { ($0 * 1000).rounded() }).count, 6)
        XCTAssertEqual(shown[0], shown[4])
        XCTAssertNotEqual(shown[4], shown[5])
        XCTAssertEqual(shown[5], 1.0 / 6, accuracy: 1e-6)
        // the keyframes themselves are untouched; without the effect the move is smooth again
        XCTAssertEqual(c.keyframes, before)
        c.fx = nil
        XCTAssertNil(c.fx?.steps)
        XCTAssertEqual(c.lookState.look(atSource: 0.1).transform.x, 0.1, accuracy: 1e-6)
    }

    // MARK: Slow Shutter

    func testSlowShutterSamplesTheExposureThenHolds() {
        var fx = ClipFX.factory(.slowShutter)
        fx.slowShutter?.fps = 8
        fx.slowShutter?.shutter = 0.5
        let s = try! XCTUnwrap(fx.steps)
        XCTAssertEqual(s.open, 0.5 / 8, accuracy: 1e-9)
        let times = s.shutterTimes(0.3, count: 32)
        XCTAssertEqual(times.count, 32)
        XCTAssertEqual(times.first!, 0.25, accuracy: 1e-9)          // the step 0.25...0.375 opens at its start
        XCTAssertEqual(times.last!, 0.25 + 0.0625, accuracy: 1e-9)  // and closes half way
        // every output frame of the same step gets the same exposure (held)
        XCTAssertEqual(s.shutterTimes(0.26, count: 32), times)
        XCTAssertEqual(s.shutterTimes(0.37, count: 32), times)
        XCTAssertNotEqual(s.shutterTimes(0.38, count: 32), times)
        // the held frame is the middle of the exposure
        XCTAssertEqual(s.held(0.3), 0.25 + 0.03125, accuracy: 1e-9)
        // more sub-frames in the export than while editing
        XCTAssertGreaterThan(FrameSteps.samples(preview: false), FrameSteps.samples(preview: true))
        XCTAssertGreaterThanOrEqual(FrameSteps.samples(preview: true, saving: true), 4)
        // it blurs with the neighbouring frames
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 5)
        XCTAssertFalse(c.needsNeighbours)
        c.fx = fx
        XCTAssertTrue(c.needsNeighbours)
    }

    /// The long exposure averages many sub-frames: a square sliding across leaves a smear of even, lower alpha.
    func testSlowShutterAveragesSubFrames() {
        let rect = CGRect(x: 0, y: 0, width: 64, height: 8)
        let square = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let n = 32
        let frames = (0..<n).map { k in square.transformed(by: CGAffineTransform(translationX: CGFloat(k) * 56 / CGFloat(n - 1), y: 0)) }
        let px = pixels(FXRenderer.average(frames), rect)
        // the middle of the path is only covered by a few of the 32 placements: partly see-through
        let mid = Int(alpha(px, 64, 32, 4))
        XCTAssertGreaterThan(mid, 10)
        XCTAssertLessThan(mid, 80)
        // along the whole smear, no gaps (enough sub-frames for a smooth smear)
        for x in 2..<62 { XCTAssertGreaterThan(alpha(px, 64, x, 4), 0, "gap at \(x)") }
    }

    // MARK: Drop Shadow

    /// The shadow follows the picture's shape (an L, like a crop shape), not its bounding box.
    func testShadowFollowsTheShape() {
        let canvas = CGSize(width: 100, height: 100)
        let white = CIImage(color: .white)
        // an L: a bar along the bottom and one up the left side; the top right of its box is empty
        let shape = white.cropped(to: CGRect(x: 20, y: 20, width: 60, height: 15))
            .composited(over: white.cropped(to: CGRect(x: 20, y: 20, width: 15, height: 60)))
        var s = DropShadowFX()
        s.blur = 0
        s.opacity = 1
        s.distance = 1
        s.angle = 0                     // straight to the right
        let g = s.geometry(size: canvas, scale: 1)
        XCTAssertEqual(g.dx, 8, accuracy: 1e-6)
        XCTAssertEqual(g.dy, 0, accuracy: 1e-6)
        let out = FXRenderer.dropShadow(shape, s, scale: 1, size: canvas)
        let px = pixels(out, CGRect(origin: .zero, size: canvas))
        func rgba(_ x: Int, _ y: Int) -> [UInt8] { let i = ((99 - y) * 100 + x) * 4; return Array(px[i..<i + 4]) }
        // right of the bottom bar: shadow (dark, opaque)
        XCTAssertEqual(rgba(84, 25), [0, 0, 0, 255])
        // right of the upright bar (inside the L's empty corner): shadow too
        XCTAssertEqual(rgba(40, 60), [0, 0, 0, 255])
        // the empty corner farther right gets none: it follows the shape, not the box
        XCTAssertEqual(rgba(70, 60)[3], 0)
        // the picture itself stays on top
        XCTAssertEqual(rgba(25, 25), [255, 255, 255, 255])
        // the shadow's color and opacity
        s.color = RGBA(r: 1, g: 0, b: 0)
        s.opacity = 0.5
        let red = pixels(FXRenderer.dropShadow(shape, s, scale: 1, size: canvas), CGRect(origin: .zero, size: canvas))
        let i = ((99 - 25) * 100 + 84) * 4
        XCTAssertEqual(Int(red[i + 3]), 128, accuracy: 2)
        XCTAssertEqual(Int(red[i]), 128, accuracy: 2)   // premultiplied
        XCTAssertEqual(red[i + 1], 0)
    }

    func testShadowAngleAndScale() {
        var s = DropShadowFX()
        s.angle = 90                    // straight down: y goes down in Core Image's y-up space
        s.distance = 1
        let g = s.geometry(size: CGSize(width: 1080, height: 1920), scale: 0.5)
        XCTAssertEqual(g.dx, 0, accuracy: 1e-6)
        XCTAssertEqual(g.dy, -1080 * 0.5 * 0.08, accuracy: 1e-6)
        s.opacity = 0
        let img = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(FXRenderer.dropShadow(img, s, scale: 1, size: CGSize(width: 10, height: 10)).extent, img.extent)
    }
}
