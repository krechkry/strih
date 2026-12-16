import XCTest
import CoreImage
@testable import Bombocut

/// iOS 1.5 16 Lens Blur and Helios: saved with the clip (old saves and missing fields fall back to the factory
/// settings), the slider numbers, the sharp middle of Helios, and the kernel itself: a bright point opens up into a
/// disc, a flat picture stays flat, the subject stays sharp.
final class BokehFXTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    private func gray(_ img: CIImage, _ rect: CGRect) -> [Double] {
        let w = Int(rect.width), h = Int(rect.height)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        ctx.render(img, toBitmap: &px, rowBytes: w * 4, bounds: rect, format: .RGBA8, colorSpace: nil)
        return (0..<(w * h)).map { (Double(px[$0 * 4]) + Double(px[$0 * 4 + 1]) + Double(px[$0 * 4 + 2])) / 765 }
    }

    private func flat(_ v: Double, _ rect: CGRect) -> CIImage {
        CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: rect)
    }

    /// A dark picture with one small white light at `p` (Core Image's y-up pixels).
    private func light(at p: CGPoint, _ rect: CGRect) -> CIImage {
        flat(1, CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)).composited(over: flat(0.05, rect))
    }

    // MARK: Model

    func testDefaults() {
        let l = LensBlurFX()
        XCTAssertEqual(l.blades, .six)
        XCTAssertFalse(l.useSubject)
        XCTAssertEqual(l.subject, .person)
        let h = HeliosFX()
        XCTAssertTrue(h.useSubject)
        XCTAssertGreaterThan(h.swirl, 0)
        XCTAssertFalse(l.params.isOff)
        XCTAssertFalse(h.params.isOff)
        XCTAssertNil(l.params.subject)
        XCTAssertEqual(h.params.subject, .person)
    }

    func testSavedAndLoaded() throws {
        var l = LensBlurFX()
        l.amount = 0.8; l.blades = .nine; l.imperfections = 0.9; l.highlights = 0.2; l.useSubject = true; l.subject = .subject
        var h = HeliosFX()
        h.swirl = 1; h.sharpArea = 0.1; h.useSubject = false
        for fx in [ClipFX(kind: .lensBlur, lens: l), ClipFX(kind: .helios, helios: h)] {
            let back = try JSONDecoder().decode(ClipFX.self, from: JSONEncoder().encode(fx))
            XCTAssertEqual(back, fx)
        }
        // the blades are saved as their number
        let json = String(data: try JSONEncoder().encode(l), encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("\"blades\":9"), json)
    }

    func testMissingAndBrokenFieldsFallBack() throws {
        let l = try JSONDecoder().decode(LensBlurFX.self, from: Data(#"{"amount":0.2,"blades":4,"subject":"cat"}"#.utf8))
        XCTAssertEqual(l.amount, 0.2)
        XCTAssertEqual(l.blades, .six)          // 4 blades isn't offered
        XCTAssertEqual(l.subject, .person)
        XCTAssertEqual(l.imperfections, LensBlurFX().imperfections)
        let h = try JSONDecoder().decode(HeliosFX.self, from: Data("{}".utf8))
        XCTAssertEqual(h, HeliosFX())
        // a Lens Blur saved without its settings still opens, with the factory ones
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"lensBlur"}"#.utf8))
        XCTAssertEqual(fx.lensSettings, LensBlurFX())
        XCTAssertNotNil(fx.bokeh)
        XCTAssertNil(ClipFX.factory(.vhs).bokeh)
    }

    func testStackKeepsThemAndOldAppsSkipUnknown() throws {
        let all = [ClipFX.factory(.dadcam), ClipFX.factory(.lensBlur), ClipFX.factory(.helios)]
        let (first, more) = FXStack.split(all)
        XCTAssertEqual(first?.kind, .dadcam)
        XCTAssertEqual(more?.map(\.kind), [.lensBlur, .helios])
        XCTAssertEqual(FXStack.joined(first, more).map(\.kind), [.dadcam, .lensBlur, .helios])
    }

    func testFactoryAndLibrary() {
        XCTAssertEqual(ClipFX.factory(.lensBlur).lens, LensBlurFX())
        XCTAssertEqual(ClipFX.factory(.helios).helios, HeliosFX())
        XCTAssertTrue(FXKind.library.contains(.lensBlur))
        XCTAssertTrue(FXKind.library.contains(.helios))
        XCTAssertEqual(FXKind.lensBlur.title, "Lens Blur")
        XCTAssertEqual(FXKind.helios.title, "Helios")
    }

    func testTextsDontTakeThem() {
        let text = Overlay(kind: .text("Hi"), start: 0, duration: 1)
        XCTAssertFalse(FXKind.lensBlur.fits(text))
        XCTAssertFalse(FXKind.helios.fits(text))
    }

    // MARK: Numbers

    func testRadiusGrowsWithAmount() {
        XCTAssertEqual(BokehParams.radius(0), 0)
        XCTAssertLessThan(BokehParams.radius(0.2), BokehParams.radius(0.6))
        XCTAssertEqual(BokehParams.radius(1), 0.05, accuracy: 1e-9)
        XCTAssertEqual(BokehParams.radius(.nan), 0)
        var l = LensBlurFX()
        l.amount = 0
        XCTAssertTrue(l.params.isOff)
    }

    func testImperfectionsOffIsClean() {
        var l = LensBlurFX()
        l.imperfections = 0
        let p = l.params
        XCTAssertEqual(p.catEye, 0); XCTAssertEqual(p.onion, 0); XCTAssertEqual(p.fringe, 0); XCTAssertEqual(p.uneven, 0)
        l.imperfections = 1
        XCTAssertGreaterThan(l.params.catEye, 0)
        XCTAssertFalse(l.params.helios)   // only Helios swirls
    }

    /// Helios (reworked after Krystof's first test): the discs keep their size and shape in the middle and turn
    /// into cat's eyes toward the edges, narrow across and long along the circle; Swirl 0 keeps them nearly round.
    func testHeliosCatsEyes() {
        let p = HeliosFX().params
        XCTAssertTrue(p.helios)
        XCTAssertEqual(p.catsEye(at: 0).width, 1, accuracy: 1e-9)
        XCTAssertEqual(p.catsEye(at: 0).length, 1, accuracy: 1e-9)
        let edge = p.catsEye(at: 1)
        XCTAssertLessThan(edge.width, 0.7)
        XCTAssertGreaterThan(edge.length / edge.width, 1.6)   // an oval along the circle
        XCTAssertLessThan(p.catsEye(at: 0.5).length / p.catsEye(at: 0.5).width, edge.length / edge.width)
        var calm = HeliosFX()
        calm.swirl = 0
        let c = calm.params.catsEye(at: 1)
        XCTAssertLessThan(c.length / c.width, edge.length / edge.width)
        // the discs grow a bit toward the edges (field curvature), never vanish in the middle
        XCTAssertEqual(p.size(at: 0), p.center, accuracy: 1e-9)
        XCTAssertGreaterThan(p.size(at: 0), 0.4)
        XCTAssertEqual(p.size(at: 1), 1, accuracy: 1e-9)
        XCTAssertEqual(LensBlurFX().params.size(at: 0), 1)   // Lens Blur: the same disc everywhere
        XCTAssertEqual(LensBlurFX().params.catsEye(at: 1).width, 1)
    }

    func testHeliosSharpMiddle() {
        let p = HeliosFX().params
        XCTAssertGreaterThan(p.sharp, 0)
        var big = HeliosFX()
        big.sharpArea = 1
        XCTAssertGreaterThan(big.params.sharp, p.sharp)
        big.sharpArea = 0
        XCTAssertEqual(big.params.sharp, 0)   // the whole frame blurs
    }

    func testWorkScale() {
        XCTAssertEqual(BokehRenderer.workScale(radiusPx: 5, rings: 6), 1)
        XCTAssertEqual(BokehRenderer.workScale(radiusPx: 108, rings: 6), 0.1, accuracy: 1e-9)
        XCTAssertGreaterThan(BokehRenderer.workScale(radiusPx: 50, rings: BokehRenderer.rings(preview: false, saving: false)),
                             BokehRenderer.workScale(radiusPx: 50, rings: BokehRenderer.rings(preview: true, saving: false)))
        XCTAssertLessThan(BokehRenderer.rings(preview: true, saving: true), BokehRenderer.rings(preview: true, saving: false))
    }

    // MARK: Render

    func testKernelCompiles() {
        XCTAssertNotNil(BokehRenderer.kernel)
    }

    func testLightOpensIntoADisc() {
        let size = CGSize(width: 160, height: 120), rect = CGRect(origin: .zero, size: size)
        let img = light(at: CGPoint(x: 80, y: 60), rect)
        var l = LensBlurFX()
        l.amount = 0.8
        let out = BokehRenderer.render(img, l.params, size: size, rings: 10, mask: nil)
        XCTAssertEqual(out.extent, rect)
        let px = gray(out, rect)
        let before = gray(img, rect)
        let w = Int(size.width)
        // a few pixels off the light: dark before, lit by the disc after
        let off = 60 * w + 80 + 3
        XCTAssertLessThan(before[off], 0.1)
        XCTAssertGreaterThan(px[off], before[off] + 0.03)
        // far away it stays dark
        XCTAssertLessThan(px[5 * w + 5], 0.12)
    }

    /// Helios: a light near the right edge opens into an oval along the circle around the center (up and down
    /// here), not across it (left and right), and the picture isn't smeared sideways.
    func testHeliosLightTurnsIntoAnOvalAlongTheCircle() {
        let size = CGSize(width: 200, height: 120), rect = CGRect(origin: .zero, size: size)
        let img = light(at: CGPoint(x: 180, y: 60), rect)
        var h = HeliosFX()
        h.amount = 1
        h.swirl = 1
        h.sharpArea = 0
        let px = gray(BokehRenderer.render(img, h.params, size: size, rings: 10, mask: nil), rect)
        let w = Int(size.width)
        func at(_ x: Int, _ y: Int) -> Double { px[y * w + x] }
        for k in [6, 7] {
            XCTAssertGreaterThan(at(180, 60 + k), at(180 - k, 60) + 0.02, "\(k)")
            XCTAssertGreaterThan(at(180, 60 - k), at(180 + k, 60) + 0.02, "\(k)")
        }
    }

    func testFlatStaysFlatAndOffIsUntouched() {
        let size = CGSize(width: 96, height: 64), rect = CGRect(origin: .zero, size: size)
        let mean = gray(BokehRenderer.render(flat(0.5, rect), HeliosFX().params, size: size, rings: 6, mask: nil), rect)
            .reduce(0, +) / Double(Int(size.width * size.height))
        XCTAssertEqual(mean, 0.5, accuracy: 0.02)
        var off = LensBlurFX()
        off.amount = 0
        let img = light(at: CGPoint(x: 40, y: 30), rect)
        XCTAssertEqual(gray(BokehRenderer.render(img, off.params, size: size, rings: 6, mask: nil), rect), gray(img, rect))
    }

    func testSubjectStaysSharp() {
        let size = CGSize(width: 120, height: 80), rect = CGRect(origin: .zero, size: size)
        let img = light(at: CGPoint(x: 30, y: 40), rect)
        // the subject covers the left half
        let mask = flat(1, CGRect(x: 0, y: 0, width: 60, height: 80)).composited(over: flat(0, rect))
        var l = LensBlurFX()
        l.amount = 1
        let out = gray(BokehRenderer.render(img, l.params, size: size, rings: 6, mask: mask), rect)
        XCTAssertEqual(out, gray(img, rect).enumerated().map { i, v in i % Int(size.width) < 50 ? v : out[i] })
    }
}
