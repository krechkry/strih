import CoreImage
import XCTest
@testable import Bombocut

/// Gaussian Blur (iOS 1.5.2, inbox 2026-12-21): a plain soft blur with one slider, on clips, layers, Stacks and
/// adjustment layers (its edge on a see-through layer: `LayerAlphaEdgeTests`).
final class GaussianBlurFXTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    private func pixel(_ img: CIImage, _ x: Int, _ y: Int) -> [Float] {
        var px = [Float](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                   format: .RGBAf, colorSpace: nil)
        return px
    }

    func testSliderToSigma() {
        XCTAssertEqual(GaussianBlurFX(amount: 0).sigma(short: 1080), 0)
        XCTAssertEqual(GaussianBlurFX(amount: 1).sigma(short: 1080), 43.2, accuracy: 1e-9)
        let low = GaussianBlurFX(amount: 0.25).sigma(short: 1080), mid = GaussianBlurFX(amount: 0.5).sigma(short: 1080)
        XCTAssertGreaterThan(low, 0)
        XCTAssertLessThan(low * 2, mid)                     // gentle at the bottom
        XCTAssertEqual(GaussianBlurFX(amount: .nan).sigma(short: 1080), 0)
    }

    func testBlursTheClipAndKeepsItsEdges() {
        let size = CGSize(width: 200, height: 100)
        // left half black, right half white
        let pic = CIImage(color: .white).cropped(to: CGRect(x: 100, y: 0, width: 100, height: 100))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)))
        let out = FXRenderer.gaussian(pic, GaussianBlurFX(amount: 0.6), size: size)
        XCTAssertEqual(out.extent, CGRect(origin: .zero, size: size))
        let edge = pixel(out, 99, 50)[0]
        XCTAssertGreaterThan(edge, 0.2)                     // soft across the line
        XCTAssertLessThan(edge, 0.8)
        XCTAssertEqual(pixel(out, 199, 50)[0], 1, accuracy: 0.01)   // the frame's side doesn't go dark
        XCTAssertEqual(pixel(out, 199, 50)[3], 1, accuracy: 0.001)
        XCTAssertEqual(FXRenderer.gaussian(pic, GaussianBlurFX(amount: 0), size: size), pic)
        // the same through the whole frame looks (Stacks, adjustment layers)
        let fx = ClipFX.factory(.gaussianBlur)
        XCTAssertGreaterThan(pixel(FXRenderer.frameLooks(pic, [fx], at: 0, size: size, preview: false), 99, 50)[0], 0.2)
    }

    func testSavedOfferedAndFitsEverywhere() throws {
        var fx = ClipFX.factory(.gaussianBlur)
        fx.gaussian?.amount = 0.8
        let back = try JSONDecoder().decode(ClipFX.self, from: JSONEncoder().encode(fx))
        XCTAssertEqual(back, fx)
        let bare = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"gaussianBlur","gaussian":{}}"#.utf8))
        XCTAssertEqual(bare.gaussianSettings.amount, 0.4)
        XCTAssertEqual(FXKind.gaussianBlur.title, "Gaussian Blur")
        XCTAssertTrue(FXKind.library.contains(.gaussianBlur))
        XCTAssertTrue(FXKind.gaussianBlur.onWholeFrame)
        XCTAssertTrue(FXKind.gaussianBlur.fitsStack)
        XCTAssertTrue(FXKind.gaussianBlur.fits(Overlay(kind: .text("Hi"), start: 0, duration: 1)))
        XCTAssertTrue(FXKind.gaussianBlur.fits(Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)))
    }
}
