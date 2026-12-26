import CoreImage
import XCTest
@testable import Bombocut

/// iOS 1.5.2 28: an adjustment layer's Area (rectangle, ellipse, inverted), its keyframes, the effects it takes
/// since then (Censor, Censor Bar, Stop Motion, Slow Shutter) and old projects opening unchanged.
final class AdjustmentAreaTests: XCTestCase {
    private let size = CGSize(width: 100, height: 100)
    private let ctx = CIContext()

    override func setUp() {
        super.setUp()
        OverlayStore.shared.update([], canvasAspect: 1)
        FrameHold.shared.reset()
        LiveCensor.shared.reset()
    }

    override func tearDown() {
        OverlayStore.shared.update([], canvasAspect: 1)
        FrameHold.shared.reset()
        LiveCensor.shared.reset()
        super.tearDown()
    }

    // MARK: Saving

    func testOldAdjustmentLayersOpenUnchanged() throws {
        var o = Overlay(kind: .adjustment, start: 0, duration: 2)
        o.effects.saturation = -1
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(o)) as! [String: Any]
        XCTAssertNil(json["area"])                  // no area: saved as before
        let back = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertNil(back.area)
        XCTAssertEqual(back, o)
        XCTAssertFalse(back.hasDrawnArea)
    }

    func testAreaIsSavedAndReadWithDefaults() throws {
        var o = Overlay(kind: .adjustment, start: 0, duration: 2)
        o.area = AdjustArea(shape: .ellipse, feather: 0.4, invert: true)
        let back = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.area, o.area)
        XCTAssertTrue(back.hasDrawnArea)
        // a part missing (or one this build doesn't know) falls back to the defaults, the layer still opens
        let partial = try JSONDecoder().decode(AdjustArea.self, from: Data(#"{"shape":"people"}"#.utf8))
        XCTAssertEqual(partial.shape, .people)
        XCTAssertEqual(partial.feather, AdjustArea().feather)
        XCTAssertFalse(partial.invert)
        let unknown = try JSONDecoder().decode(AdjustArea.self, from: Data(#"{"shape":"star","invert":true}"#.utf8))
        XCTAssertEqual(unknown.shape, .rect)
        XCTAssertTrue(unknown.invert)
    }

    func testFirstDrawnAreaStartsInTheMiddleAndKeepsAPlacedOne() {
        var o = Overlay(kind: .adjustment, start: 0, duration: 2)
        o.keyframes = [Keyframe(t: 0, .move(ClipTransform())), Keyframe(t: 0, .adjust(AdjustLook(opacity: 1))),
                       Keyframe(t: 1, .move(ClipTransform())), Keyframe(t: 1, .adjust(AdjustLook(opacity: 0.5)))]
        o.startDrawnArea()
        XCTAssertEqual(o.transform.scale, AdjustArea.startScale)
        XCTAssertEqual(o.keyframes.compactMap(\.transform?.scale), [AdjustArea.startScale, AdjustArea.startScale])
        XCTAssertEqual(o.keyframes.compactMap(\.adjust?.opacity), [1, 0.5])   // the opacity keyframes stay
        o.keyframes[2].transform?.x = 0.2
        o.startDrawnArea()                                 // placed already: kept
        XCTAssertEqual(o.keyframes[2].transform?.x, 0.2)
    }

    // MARK: Which effects

    func testAdjustmentLayersTakeCensorAndTimeEffectsButNoShadows() {
        let adj = Overlay(kind: .adjustment, start: 0, duration: 1)
        for k in [FXKind.censor, .censorBar, .stopMotion, .slowShutter] {
            XCTAssertTrue(k.fits(adj), "\(k)")
            XCTAssertFalse(k.fitsStack, "\(k)")   // a Stack still doesn't
        }
        XCTAssertFalse(FXKind.dropShadow.fits(adj))
        XCTAssertFalse(FXKind.contactShadow.fits(adj))
        var o = adj
        o.fxs = [ClipFX.factory(.stopMotion), ClipFX.factory(.censor), ClipFX.factory(.dropShadow)]
        XCTAssertEqual(o.shownFXs.map(\.kind), [.stopMotion, .censor])
    }

    // MARK: Area

    /// A rectangle half the canvas in the middle: grey inside, the red frame untouched outside; inverted the other
    /// way round.
    func testRectangleAreaChangesOnlyInside() {
        let red = solid(1, 0, 0)
        var adj = Overlay(kind: .adjustment, start: 0, duration: 2)
        adj.effects.saturation = -1
        adj.area = AdjustArea(shape: .rect, feather: 0)
        adj.startDrawnArea()
        let out = OverlayRenderer.shared.adjusted(red, adj, at: 1, size: size)
        assertGrey(pixel(out, 50, 50))
        assertRed(pixel(out, 10, 10))
        assertRed(pixel(out, 90, 50))
        adj.area?.invert = true
        let inv = OverlayRenderer.shared.adjusted(red, adj, at: 1, size: size)
        assertRed(pixel(inv, 50, 50))
        assertGrey(pixel(inv, 10, 10))
    }

    /// An ellipse leaves the corners of its box alone.
    func testEllipseAreaSkipsTheCornersOfItsBox() {
        var adj = Overlay(kind: .adjustment, start: 0, duration: 2)
        adj.effects.saturation = -1
        adj.area = AdjustArea(shape: .ellipse, feather: 0)
        adj.transform = ClipTransform(scale: 0.8)   // a box from 10 to 90
        let out = OverlayRenderer.shared.adjusted(solid(1, 0, 0), adj, at: 1, size: size)
        assertGrey(pixel(out, 50, 50))
        assertRed(pixel(out, 14, 14))               // inside the box, outside the ellipse
    }

    /// Stretched and moved: the area follows the layer's placement (canvas fractions, + = right / down).
    func testAreaFollowsThePlacement() {
        var t = ClipTransform(x: 0.25, y: -0.25, scale: 0.5)
        t.stretchX = 0.6
        let b = AdjustArea.box(t, size: size)
        XCTAssertEqual(b.center.x, 75, accuracy: 0.01)
        XCTAssertEqual(b.center.y, 75, accuracy: 0.01)   // y up: a quarter up from the middle
        XCTAssertEqual(b.width, 30, accuracy: 0.01)
        XCTAssertEqual(b.height, 50, accuracy: 0.01)
    }

    /// Keyframes move the area: on the left at the start, on the right at the end, the same easing as a layer.
    func testKeyframedAreaMoves() {
        var adj = Overlay(kind: .adjustment, start: 0, duration: 2)
        adj.effects.saturation = -1
        adj.area = AdjustArea(shape: .rect, feather: 0)
        adj.sharedKeyframes = [OverlayKey(t: 0, transform: ClipTransform(x: -0.3, y: 0, scale: 0.3), opacity: 1),
                    OverlayKey(t: 2, transform: ClipTransform(x: 0.3, y: 0, scale: 0.3), opacity: 1)].map(\.shared)
        let red = solid(1, 0, 0)
        let start = OverlayRenderer.shared.adjusted(red, adj, at: 0, size: size)
        assertGrey(pixel(start, 20, 50))
        assertRed(pixel(start, 80, 50))
        let end = OverlayRenderer.shared.adjusted(red, adj, at: 1.999, size: size)
        assertRed(pixel(end, 20, 50))
        assertGrey(pixel(end, 80, 50))
        // the opacity keyframes still mix the change with the frame
        adj.keyframes += [Keyframe(t: 0, .adjust(AdjustLook(opacity: 1))), Keyframe(t: 2, .adjust(AdjustLook(opacity: 0)))]
        adj.keyframes.sortByTime()
        let fading = OverlayRenderer.shared.adjusted(red, adj, at: 1.999, size: size)
        assertRed(pixel(fading, 80, 50))
    }

    // MARK: Time effects

    /// Stop Motion at 10 a second: three frames show the first one, the fourth starts the next step.
    /// Track on an adjustment layer moves its area: the hint says so, not "overlay" (inbox 2026-12-23).
    @MainActor
    func testPickHintNamesTheArea() {
        var p = Project(name: "hint")
        let adj = Overlay(kind: .adjustment, start: 0, duration: 3), text = Overlay(kind: .text("hi"), start: 0, duration: 3)
        p.overlays = [adj, text]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        XCTAssertEqual(model.pickHint, "Tap or roughly box the subject")
        model.pinPickOverlay = text.id
        XCTAssertTrue(model.pickHint.contains("overlay"))
        model.pinPickOverlay = adj.id
        XCTAssertTrue(model.pickHint.contains("area"))
    }

    func testStopMotionHoldsTheWholeFrame() {
        var adj = Overlay(kind: .adjustment, start: 0, duration: 2)
        var fx = ClipFX.factory(.stopMotion)
        fx.stopMotion?.fps = 10
        adj.fxs = [fx]
        let frames = [solid(1, 0, 0), solid(0, 1, 0), solid(0, 0, 1), solid(1, 1, 1)]
        let out = frames.enumerated().map { f, img in
            pixel(OverlayRenderer.shared.adjusted(img, adj, at: Double(f) / 30, size: size), 50, 50)
        }
        for f in 0..<3 { assertRed(out[f], "frame \(f)") }
        XCTAssertGreaterThan(Int(out[3][1]), 240)   // white: the next step
        XCTAssertGreaterThan(Int(out[3][2]), 240)
    }

    /// Holding a frame changes only the motion: what the clip under it was given (Adjust, a negative, a fade) keeps
    /// its colors. Worked out the way the compositor does it, in its Rec. 709 working space.
    func testHeldFramesKeepTheColorsUnderThem() {
        let frames = CIContext(options: [.workingColorSpace: FrameCompositor.videoSpace])
        func shown(_ img: CIImage) -> [Int] {
            var px = [UInt8](repeating: 0, count: 4)
            frames.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 50, y: 50, width: 1, height: 1), format: .RGBA8,
                          colorSpace: FrameCompositor.videoSpace)
            return px.prefix(3).map(Int.init)
        }
        let skin = CIImage(color: CIColor(red: 0.59, green: 0.43, blue: 0.35, colorSpace: FrameCompositor.videoSpace)!)
            .cropped(to: CGRect(origin: .zero, size: size))
        var bright = Effects()
        bright.exposure = 0.25
        bright.contrast = 0.4
        let looks: [(String, CIImage)] = [
            ("plain", skin),
            ("adjust", EffectsRenderer.color(skin, bright)),
            ("negative", FXRenderer.invert(skin, ClipFX.factory(.invertColor).invertSettings)),
            ("half faded", skin.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: CIImage(color: .black).cropped(to: skin.extent), kCIInputTimeKey: 0.5])),
        ]
        for kind in [FXKind.stopMotion, .slowShutter] {
            for (name, under) in looks {
                FrameHold.shared.reset()
                var adj = Overlay(kind: .adjustment, start: 0, duration: 2)
                adj.fxs = [ClipFX.factory(kind)]
                let want = shown(under), got = shown(OverlayRenderer.shared.adjusted(under, adj, at: 0, size: size))
                for (a, b) in zip(want, got) { XCTAssertEqual(a, b, accuracy: 2, "\(kind) over \(name): \(got), under it \(want)") }
            }
        }
    }

    /// Slow Shutter at 10 a second with the shutter open all the step: the second step shows the first step's
    /// frames and its own first one averaged (a grey from red, green, blue and black).
    func testSlowShutterAveragesTheFramesBefore() {
        var adj = Overlay(kind: .adjustment, start: 0, duration: 2)
        var fx = ClipFX.factory(.slowShutter)
        fx.slowShutter?.fps = 10
        fx.slowShutter?.shutter = 1
        adj.fxs = [fx]
        let frames = [solid(1, 0, 0), solid(0, 1, 0), solid(0, 0, 1), solid(0, 0, 0)]
        var out: [[UInt8]] = []
        for (f, img) in frames.enumerated() {
            out.append(pixel(OverlayRenderer.shared.adjusted(img, adj, at: Double(f) / 30, size: size), 50, 50))
        }
        assertRed(out[1])                            // the first step holds its first frame
        let p = out[3]
        XCTAssertLessThan(abs(Int(p[0]) - Int(p[1])), 20, "\(p)")
        XCTAssertLessThan(abs(Int(p[1]) - Int(p[2])), 20, "\(p)")
        XCTAssertGreaterThan(Int(p[0]), 40, "\(p)")
        XCTAssertLessThan(Int(p[0]), 220, "\(p)")
    }

    // MARK: Censor

    /// A drawn Censor area on an adjustment layer covers that part of the finished frame (squares over a fine
    /// checkerboard turn it flat), the rest stays sharp.
    func testCensorAreaOnTheFinishedFrame() {
        let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputColor0": CIColor.white, "inputColor1": CIColor.black, "inputWidth": 2, "inputSharpness": 1,
        ])!.outputImage!.cropped(to: CGRect(origin: .zero, size: size))
        var adj = Overlay(kind: .adjustment, start: 0, duration: 2)
        var fx = ClipFX.factory(.censor)
        fx.censor?.style = .blur
        fx.censor?.blockSize = 1
        fx.censor?.area = .rect
        fx.censor?.feather = 0
        fx.censor?.box = CensorBox(x: 0, y: 0, w: 0.5, h: 1)   // the left half
        adj.fxs = [fx]
        let out = OverlayRenderer.shared.adjusted(checker, adj, at: 1, size: size)
        // left: blurred to grey; right: still black and white
        let l = (20..<30).map { Int(pixel(out, $0, 50)[0]) }
        XCTAssertLessThan(l.max()! - l.min()!, 40, "\(l)")
        let r = (70..<80).map { Int(pixel(out, $0, 50)[0]) }
        XCTAssertGreaterThan(r.max()! - r.min()!, 200, "\(r)")
    }

    func testLiveRegionsAndBars() {
        var c = CensorFX()
        c.area = .ellipse
        c.box = CensorBox(x: 0.1, y: 0.1, w: 0.2, h: 0.2)
        c.faces = true
        c.eyeBlur = true
        c.eyes = true
        let sight = CensorSight(faces: [TrackSample(t: 0, x: 0.6, y: 0.5, w: 0.2, h: 0.2)],
                                eyes: [EyeSample(t: 0, lx: 0.55, ly: 0.45, rx: 0.65, ry: 0.45)])
        let r = c.liveRegions(sight, size: size)
        XCTAssertEqual(r.count, 3)                   // the drawn area, the face, the eyes
        XCTAssertTrue(r[0].ellipse)
        XCTAssertEqual(r[0].rect.minX, 0.1, accuracy: 1e-9)
        XCTAssertEqual(r[1].rect, CensorFaces.cover(sight.faces[0]))
        XCTAssertEqual(c.liveBars(sight, size: size).count, 1)
        c.eyes = false
        XCTAssertTrue(c.liveBars(sight, size: size).isEmpty)
        XCTAssertTrue(c.looksForFaces)
        XCTAssertTrue(c.looksForEyes)
    }

    /// A face the detector misses for a frame stays covered from the frames just before; one seen too long ago
    /// doesn't, and one this frame sees again isn't doubled.
    func testSightingsAreHeldForAMoment() {
        let face = TrackSample(t: 0, x: 0.5, y: 0.5, w: 0.2, h: 0.2)
        let other = TrackSample(t: 0, x: 0.1, y: 0.1, w: 0.1, h: 0.1)
        let recent: [(t: Double, sight: CensorSight)] = [
            (0.9, CensorSight(faces: [face])),
            (0.2, CensorSight(faces: [other])),     // too long ago
        ]
        let missed = CensorSight.merged(CensorSight(), at: 1, recent: recent)
        XCTAssertEqual(missed.faces.count, 1)
        let seen = CensorSight.merged(CensorSight(faces: [TrackSample(t: 1, x: 0.52, y: 0.5, w: 0.2, h: 0.2)]), at: 1, recent: recent)
        XCTAssertEqual(seen.faces.count, 1)
    }

    // MARK: Helpers

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(origin: .zero, size: size))
    }

    private func assertGrey(_ px: [UInt8], _ note: String = "", line: UInt = #line) {
        XCTAssertLessThan(abs(Int(px[0]) - Int(px[1])), 12, "grey \(note): \(px)", line: line)
        XCTAssertLessThan(abs(Int(px[1]) - Int(px[2])), 12, "grey \(note): \(px)", line: line)
    }

    private func assertRed(_ px: [UInt8], _ note: String = "", line: UInt = #line) {
        XCTAssertGreaterThan(Int(px[0]), 240, "red \(note): \(px)", line: line)
        XCTAssertLessThan(Int(px[1]), 15, "red \(note): \(px)", line: line)
        XCTAssertLessThan(Int(px[2]), 15, "red \(note): \(px)", line: line)
    }

    private func pixel(_ img: CIImage, _ x: Int, _ y: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px
    }
}
