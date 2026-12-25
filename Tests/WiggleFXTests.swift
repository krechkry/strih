import CoreImage
import XCTest
@testable import Bombocut

/// Wiggle (iOS 1.5.2 37, Krystof 2026-12-22): the picture moved by a smooth noise over time. The noise is the same
/// for the same clip every time (preview = export), the move is a part of the short side (the same look at any
/// resolution) and on a see-through layer the edge moves out with the colors (on its edge also in
/// `LayerAlphaEdgeTests`).
final class WiggleFXTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                          .workingFormat: CIFormat.RGBAf])

    // MARK: Settings

    func testReachIsAPartOfTheShortSide() {
        let w = WiggleFX()
        XCTAssertEqual(w.reach(short: 2160), 2 * w.reach(short: 1080), accuracy: 1e-9)
        XCTAssertEqual(WiggleFX(amount: 1).reach(short: 1080), 86.4, accuracy: 1e-9)
        XCTAssertEqual(WiggleFX(amount: 0).reach(short: 1080), 0)
        XCTAssertEqual(WiggleFX(amount: .nan).reach(short: 1080), 0)
        XCTAssertLessThan(WiggleFX(amount: 0.2).reach(short: 1080), WiggleFX(amount: 0.6).reach(short: 1080))
        // the default is a gentle hand made wobble: at most about 14 px on a 1080 picture, most pixels a few
        XCTAssertEqual(w.reach(short: 1080), 14.2, accuracy: 0.2)
        // the waves too: from a fine shimmer to big slow waves, a part of the short side
        XCTAssertEqual(w.wavelength(short: 2160), 2 * w.wavelength(short: 1080), accuracy: 1e-9)
        XCTAssertEqual(WiggleFX(size: 0).wavelength(short: 1000), 15, accuracy: 1e-9)
        XCTAssertEqual(WiggleFX(size: 1).wavelength(short: 1000), 600, accuracy: 1e-9)
        // Speed 0 holds still (the smooth one)
        XCTAssertEqual(WiggleFX(speed: 0).rate, 0)
        XCTAssertEqual(WiggleFX(speed: 1).rate, 6, accuracy: 1e-9)
    }

    func testTimeIsSecondsNotFrames() {
        // the noise's place in time comes from seconds only: 24, 30 and 60 fps land on the same spot at 1 s
        XCTAssertEqual(WiggleNoise.phase(0.5, rate: 2), 1, accuracy: 1e-6)
        XCTAssertEqual(WiggleNoise.phase(24.0 / 24.0, rate: 1.3), WiggleNoise.phase(60.0 / 60.0, rate: 1.3))
        // still: always the same spot
        XCTAssertEqual(WiggleNoise.phase(3, rate: 0), 0)
        XCTAssertEqual(WiggleNoise.phase(.nan, rate: 1), 0)
        // a long video stays in small numbers
        XCTAssertLessThan(WiggleNoise.phase(3600, rate: 6), WiggleNoise.period)
    }

    // MARK: Noise

    func testSeedIsFixedPerName() {
        let a = WiggleFX.seed("clip 6D3F1C2A-1111-2222-3333-444455556666")
        XCTAssertEqual(a, WiggleFX.seed("clip 6D3F1C2A-1111-2222-3333-444455556666"))
        XCTAssertEqual(WiggleFX.seed(""), Int(2_166_136_261 % 251))
        let many = Set((0..<40).map { WiggleFX.seed("layer \($0)") })
        XCTAssertGreaterThan(many.count, 30)          // different clips wiggle their own way
        XCTAssertTrue(many.allSatisfy { (0..<251).contains($0) })
    }

    func testNoiseIsTheSameForTheSameSeedAndSmooth() {
        var sameSeed = true, otherSeedDiffers = 0, inRange = true
        var biggestStep: Float = 0
        for i in 0..<200 {
            let x = Float(i % 20) * 0.37, y = Float(i / 20) * 0.53, z = Float(i) * 0.11
            let a = WiggleNoise.offset(x, y, z, seed: 17), b = WiggleNoise.offset(x, y, z, seed: 17)
            if a.dx != b.dx || a.dy != b.dy { sameSeed = false }
            let c = WiggleNoise.offset(x, y, z, seed: 18)
            if abs(a.dx - c.dx) > 0.01 { otherSeedDiffers += 1 }
            if abs(a.dx) > 1 || abs(a.dy) > 1 { inRange = false }
            // a hundredth of a cell further: hardly a change (no jumps in the picture)
            let d = WiggleNoise.offset(x + 0.01, y, z + 0.01, seed: 17)
            biggestStep = max(biggestStep, abs(d.dx - a.dx), abs(d.dy - a.dy))
        }
        XCTAssertTrue(sameSeed)
        XCTAssertGreaterThan(otherSeedDiffers, 150)
        XCTAssertTrue(inRange)
        XCTAssertLessThan(biggestStep, 0.06)
        // sideways and up are not the same move
        let o = WiggleNoise.offset(3.3, 1.7, 2.2, seed: 5)
        XCTAssertNotEqual(o.dx, o.dy)
    }

    func testTimeRepeatsSeamlessly() {
        for i in 0..<20 {
            let x = Float(i) * 0.71, y = Float(i) * 0.29
            let start = WiggleNoise.offset(x, y, 0, seed: 9)
            let end = WiggleNoise.offset(x, y, WiggleNoise.period, seed: 9)
            XCTAssertEqual(start.dx, end.dx, accuracy: 1e-4)
            XCTAssertEqual(start.dy, end.dy, accuracy: 1e-4)
            let before = WiggleNoise.offset(x, y, WiggleNoise.period - 0.001, seed: 9)
            XCTAssertEqual(before.dx, end.dx, accuracy: 0.02)
        }
    }

    // MARK: The picture

    /// A picture whose red is x and green is y (0...1 at the pixel's middle): what comes out says where each pixel
    /// was taken from.
    private func ramp(_ w: Int, _ h: Int) -> CIImage {
        var px = [Float](repeating: 1, count: w * h * 4)
        for row in 0..<h {
            for x in 0..<w {
                let i = (row * w + x) * 4
                px[i] = (Float(x) + 0.5) / Float(w)
                px[i + 1] = (Float(h - 1 - row) + 0.5) / Float(h)
                px[i + 2] = 0
            }
        }
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: data, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf,
                       colorSpace: nil)
    }

    private func render(_ img: CIImage, _ rect: CGRect) -> [Float] {
        let w = Int(rect.width), h = Int(rect.height)
        var px = [Float](repeating: 0, count: w * h * 4)
        ctx.render(img, toBitmap: &px, rowBytes: w * 16, bounds: rect, format: .RGBAf, colorSpace: nil)
        return px
    }

    /// Each pixel's move in pixels (where it was taken from minus where it is), the frame's edge left out.
    private func moves(_ fx: WiggleFX, w: Int, h: Int, at t: Double = 1.5, key: String = "clip A")
        -> [(x: Int, y: Int, dx: Float, dy: Float)] {
        let size = CGSize(width: w, height: h)
        let px = render(WiggleRenderer.render(ramp(w, h), fx, at: t, size: size, key: key), CGRect(origin: .zero, size: size))
        let margin = Int(fx.reach(short: Double(min(w, h))).rounded(.up)) + 2
        var out: [(Int, Int, Float, Float)] = []
        for row in margin..<(h - margin) {
            for x in margin..<(w - margin) {
                let i = (row * w + x) * 4
                let y = h - 1 - row
                out.append((x, y, px[i] * Float(w) - (Float(x) + 0.5), px[i + 1] * Float(h) - (Float(y) + 0.5)))
            }
        }
        return out
    }

    func testThePictureMovesAsTheNoiseSays() {
        // the Core Image kernel and the Swift noise are the same math: the GPU's rounding may differ a little
        let fx = WiggleFX(amount: 1, size: 0.3, speed: 0.5)
        let w = 128, h = 96
        let short = Double(h)
        let reach = Float(fx.reach(short: short)), inv = Float(1 / fx.wavelength(short: short))
        let seed = WiggleFX.seed("clip A")
        for hold in [0, 3] {      // flowing smoothly and held
            var fx = fx
            fx.hold = hold
            check(moves(fx, w: w, h: h), z: fx.phase(at: 1.5), seed: seed, reach: reach, inv: inv)
        }
    }

    private func check(_ all: [(x: Int, y: Int, dx: Float, dy: Float)], z: Float, seed: Int, reach: Float, inv: Float) {
        var close = 0
        var biggest: Float = 0
        for m in all {
            let n = WiggleNoise.offset((Float(m.x) + 0.5) * inv, (Float(m.y) + 0.5) * inv, z, seed: seed)
            if abs(m.dx - reach * n.dx) < 0.05 * reach + 0.3, abs(m.dy - reach * n.dy) < 0.05 * reach + 0.3 { close += 1 }
            biggest = max(biggest, abs(m.dx), abs(m.dy))
        }
        XCTAssertGreaterThan(Double(close) / Double(all.count), 0.9, "\(close) of \(all.count)")
        // it moves, but never further than the reach
        XCTAssertGreaterThan(biggest, reach * 0.3)
        XCTAssertLessThanOrEqual(biggest, reach + 0.5)
    }

    func testSameLookAtAnyResolution() {
        // the same picture twice as big moves twice as far, in the same waves
        let fx = WiggleFX(amount: 0.7, size: 0.4)
        func average(_ w: Int, _ h: Int) -> Double {
            let all = moves(fx, w: w, h: h)
            return all.map { Double(hypot($0.dx, $0.dy)) }.reduce(0, +) / Double(all.count) / Double(min(w, h))
        }
        let small = average(160, 120), big = average(320, 240)
        XCTAssertGreaterThan(small, 0.002)
        XCTAssertEqual(big / small, 1, accuracy: 0.12)
    }

    func testTheSameEveryTimeOwnPerClipAndStillAtSpeedZero() {
        let fx = WiggleFX(amount: 0.8)
        let a = moves(fx, w: 96, h: 64, at: 2.2), b = moves(fx, w: 96, h: 64, at: 2.2)
        XCTAssertTrue(zip(a, b).allSatisfy { $0.dx == $1.dx && $0.dy == $1.dy })
        let other = moves(fx, w: 96, h: 64, at: 2.2, key: "clip B")
        XCTAssertGreaterThan(zip(a, other).filter { abs($0.dx - $1.dx) > 0.3 }.count, a.count / 4)
        let later = moves(fx, w: 96, h: 64, at: 2.7)
        XCTAssertGreaterThan(zip(a, later).filter { abs($0.dx - $1.dx) > 0.3 }.count, a.count / 4)
        // Speed 0: a still warp, the same at any time (the smooth one)
        var still = fx
        still.speed = 0
        still.hold = 0
        let s1 = moves(still, w: 96, h: 64, at: 0.4), s2 = moves(still, w: 96, h: 64, at: 7.9)
        XCTAssertTrue(zip(s1, s2).allSatisfy { $0.dx == $1.dx && $0.dy == $1.dy })
        // Amount 0: the picture as it is
        let pic = ramp(8, 8)
        XCTAssertEqual(WiggleRenderer.render(pic, WiggleFX(amount: 0), at: 1, size: CGSize(width: 8, height: 8), key: ""), pic)
    }

    func testOnALayerTheEdgeMovesOutWithItsColor() {
        // an opaque orange square in the middle of a see-through layer
        let box = CGSize(width: 120, height: 120)
        let orange = CIColor(red: 1, green: 0.5, blue: 0.1, alpha: 1)
        let layer = CIImage(color: orange).cropped(to: CGRect(x: 30, y: 30, width: 60, height: 60))
            .composited(over: CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: box)))
        let fx = WiggleFX(amount: 1, size: 0.2)
        let short = 120.0
        let out = WiggleRenderer.layer(layer, fx, at: 1, box: box, short: short, key: "layer X")
        // room for the edge to move out
        let reach = CGFloat(fx.reach(short: short))
        XCTAssertLessThanOrEqual(out.extent.minX, -reach)
        XCTAssertGreaterThanOrEqual(out.extent.maxX, box.width + reach)
        let px = render(out, CGRect(origin: .zero, size: box))
        var outside = 0, holes = 0, rimOff = 0, rim = 0
        for row in 0..<120 {
            for x in 0..<120 {
                let y = 119 - row
                let i = (row * 120 + x) * 4
                let a = px[i + 3]
                let inSquare = x >= 30 && x < 90 && y >= 30 && y < 90
                if !inSquare, a > 0.5 { outside += 1 }
                if inSquare, a < 0.5 { holes += 1 }
                if a > 0.05, a < 0.95 {
                    // a soft edge keeps the square's own color (no dark or light rim)
                    rim += 1
                    if abs(px[i] / a - 1) > 0.03 || abs(px[i + 1] / a - 0.5) > 0.03 || abs(px[i + 2] / a - 0.1) > 0.03 { rimOff += 1 }
                }
            }
        }
        XCTAssertGreaterThan(outside, 20)       // the edge went out into the see-through part
        XCTAssertGreaterThan(holes, 20)         // and in, somewhere else
        XCTAssertGreaterThan(rim, 0)
        XCTAssertEqual(rimOff, 0)
    }

    // MARK: Hold frames

    func testHeldShapesStandAndThenJump() {
        let fx = WiggleFX(amount: 0.8)            // a new one: 3 frames a shape
        XCTAssertEqual(fx.hold, 3)
        func at(_ frame: Int) -> [(x: Int, y: Int, dx: Float, dy: Float)] { moves(fx, w: 96, h: 64, at: Double(frame) / 30) }
        let first = at(6), last = at(8), next = at(9)
        XCTAssertTrue(zip(first, last).allSatisfy { $0.dx == $1.dx && $0.dy == $1.dy })      // it stands
        // and the next shape has nothing of the one before (no mixing): as far from it as from any other
        func apart(_ a: [(x: Int, y: Int, dx: Float, dy: Float)], _ b: [(x: Int, y: Int, dx: Float, dy: Float)]) -> Double {
            var sum = 0.0
            for (p, q) in zip(a, b) {
                let x: Float = p.dx - q.dx, y: Float = p.dy - q.dy
                sum += Double(hypot(x, y))
            }
            return sum / Double(a.count)
        }
        let jump = apart(first, next)
        var any = 0.0
        for k in 3...8 { any += apart(first, at(6 + k * 3)) / 6 }
        XCTAssertGreaterThan(jump, any * 0.6)
        XCTAssertGreaterThan(jump, 0.5)
        // no two shapes in a row look alike over a long time
        for k in 0..<60 {
            let t: Double = Double(k) * 0.1
            let a = WiggleNoise.offset(2.3, 4.1, fx.phase(at: t), seed: 5)
            let b = WiggleNoise.offset(2.3, 4.1, fx.phase(at: t + 0.1), seed: 5)
            XCTAssertNotEqual(a.dx, b.dx)
        }
    }

    func testOldOnesStaySmoothAndNewOnesAreStopMotion() throws {
        let key = "fxLast.wiggle"
        let was = UserDefaults.standard.data(forKey: key)
        defer { UserDefaults.standard.set(was, forKey: key) }
        // the smooth one is exactly what it was: the noise at `rate` steps a second
        let old = try JSONDecoder().decode(WiggleFX.self, from: Data(#"{"amount":0.4,"size":0.2,"speed":0.7}"#.utf8))
        XCTAssertTrue(old.isSmooth)
        for t in [-0.3, 0, 0.77, 12.4] { XCTAssertEqual(old.phase(at: t), WiggleNoise.phase(t, rate: old.rate)) }
        // a saved set of effects from before too
        let set = try JSONDecoder().decode(SavedFXStack.self, from: Data(
            #"{"id":"6D3F1C2A-1111-2222-3333-444455556666","name":"Mine","effects":[{"kind":"wiggle","wiggle":{"amount":0.5}}]}"#.utf8))
        XCTAssertTrue(try XCTUnwrap(set.effects.first).wiggleSettings.isSmooth)
        // put on for the first time: stop motion
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(ClipFX.remembered(.wiggle).wiggleSettings, WiggleFX())
        // last used before Hold frames was there: its other settings, and stop motion
        UserDefaults.standard.set(Data(#"{"amount":0.4,"size":0.2,"speed":0.7}"#.utf8), forKey: key)
        XCTAssertEqual(ClipFX.remembered(.wiggle).wiggleSettings, WiggleFX(amount: 0.4, size: 0.2, speed: 0.7, hold: 3))
        // set to flow on purpose: it stays so
        ClipFX(kind: .wiggle, wiggle: WiggleFX(amount: 0.4, hold: 0)).remember()
        XCTAssertTrue(ClipFX.remembered(.wiggle).wiggleSettings.isSmooth)
        // the hold is saved with the project, a wrong one plays smoothly
        let back = try JSONDecoder().decode(WiggleFX.self, from: JSONEncoder().encode(WiggleFX(hold: 7)))
        XCTAssertEqual(back.hold, 7)
        XCTAssertEqual(try JSONDecoder().decode(WiggleFX.self, from: Data(#"{"hold":"x"}"#.utf8)).hold, 0)
    }

    // MARK: Saved and offered

    func testSavedOfferedAndFitsEverywhere() throws {
        var fx = ClipFX.factory(.wiggle)
        XCTAssertEqual(fx.wiggleSettings, WiggleFX())
        fx.wiggle?.size = 0.9
        let back = try JSONDecoder().decode(ClipFX.self, from: JSONEncoder().encode(fx))
        XCTAssertEqual(back, fx)
        // one saved before Hold frames was there flows smoothly, everything else is as a new one
        let bare = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"wiggle","wiggle":{}}"#.utf8))
        XCTAssertEqual(bare.wiggleSettings, WiggleFX(hold: 0))
        XCTAssertEqual(FXKind.wiggle.title, "Wiggle")
        XCTAssertTrue(FXKind.library.contains(.wiggle))
        XCTAssertTrue(FXKind.wiggle.onWholeFrame)
        XCTAssertTrue(FXKind.wiggle.fitsStack)
        XCTAssertTrue(FXKind.wiggle.fits(Overlay(kind: .adjustment, start: 0, duration: 1)))
        XCTAssertTrue(FXKind.wiggle.fits(Overlay(kind: .text("Hi"), start: 0, duration: 1)))
        XCTAssertTrue(FXKind.wiggle.fits(Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)))
    }
}
