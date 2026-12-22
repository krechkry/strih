import CoreImage
import XCTest
@testable import Bombocut

/// Invert Color (iOS 1.5.2, inbox 2026-12-21): the colors' negative, R, G and B each on or off, the alpha stays (on
/// a see-through layer: `LayerAlphaEdgeTests`).
final class InvertColorFXTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    private func pixel(_ img: CIImage) -> [Float] {
        var px = [Float](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                   format: .RGBAf, colorSpace: nil)
        return px
    }

    /// A small patch of one color (`CIImage(color:)` takes it without the alpha in it and keeps it premultiplied).
    private func spot(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, alpha: a)).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
    }

    func testTurnsTheChosenChannels() {
        let full = pixel(FXRenderer.invert(spot(1, 0.95, 0.2), InvertColorFX()))
        XCTAssertEqual(full[0], 0, accuracy: 0.002)
        XCTAssertEqual(full[1], 0.05, accuracy: 0.002)
        XCTAssertEqual(full[2], 0.8, accuracy: 0.002)
        XCTAssertEqual(full[3], 1, accuracy: 0.001)
        // only some channels: the others stay as they were
        let red = pixel(FXRenderer.invert(spot(1, 0.95, 0.2), InvertColorFX(red: true, green: false, blue: false)))
        XCTAssertEqual(red[0], 0, accuracy: 0.002)
        XCTAssertEqual(red[1], 0.95, accuracy: 0.002)
        XCTAssertEqual(red[2], 0.2, accuracy: 0.002)
        let gb = pixel(FXRenderer.invert(spot(1, 0.95, 0.2), InvertColorFX(red: false)))
        XCTAssertEqual(gb[0], 1, accuracy: 0.002)
        XCTAssertEqual(gb[1], 0.05, accuracy: 0.002)
        XCTAssertEqual(gb[2], 0.8, accuracy: 0.002)
        // none: the picture as it was
        let pic = spot(0.3, 0.6, 0.9)
        XCTAssertEqual(FXRenderer.invert(pic, InvertColorFX(red: false, green: false, blue: false)), pic)
    }

    func testHalfSeeThroughKeepsItsAlphaAndNoDarkRim() {
        // a half see-through yellow: its negative is the same half see-through blue, not a darker one
        let px = pixel(FXRenderer.invert(spot(1, 0.95, 0.2, 0.5), InvertColorFX()))
        XCTAssertEqual(px[3], 0.5, accuracy: 0.002)
        XCTAssertEqual(px[0] / px[3], 0, accuracy: 0.004)
        XCTAssertEqual(px[1] / px[3], 0.05, accuracy: 0.004)
        XCTAssertEqual(px[2] / px[3], 0.8, accuracy: 0.004)
        // nothing stays nothing
        XCTAssertEqual(pixel(FXRenderer.invert(spot(0, 0, 0, 0), InvertColorFX()))[3], 0, accuracy: 0.0001)
        // the same through the whole frame looks (Stacks, adjustment layers)
        let looked = pixel(FXRenderer.frameLooks(spot(1, 0.95, 0.2), [ClipFX.factory(.invertColor)], at: 0,
                                                 size: CGSize(width: 4, height: 4), preview: false))
        XCTAssertEqual(looked[2], 0.8, accuracy: 0.002)
    }

    func testSavedOfferedAndFitsEverywhere() throws {
        var fx = ClipFX.factory(.invertColor)
        XCTAssertEqual(fx.invertSettings, InvertColorFX(red: true, green: true, blue: true))   // all at first
        fx.invert?.green = false
        let back = try JSONDecoder().decode(ClipFX.self, from: JSONEncoder().encode(fx))
        XCTAssertEqual(back, fx)
        let bare = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"invertColor","invert":{}}"#.utf8))
        XCTAssertEqual(bare.invertSettings, InvertColorFX())
        XCTAssertEqual(FXKind.invertColor.title, "Invert Color")
        XCTAssertTrue(FXKind.library.contains(.invertColor))
        XCTAssertTrue(FXKind.invertColor.onWholeFrame)
        XCTAssertTrue(FXKind.invertColor.fitsStack)
        XCTAssertTrue(FXKind.invertColor.fits(Overlay(kind: .text("Hi"), start: 0, duration: 1)))
        XCTAssertTrue(FXKind.invertColor.fits(Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)))
    }
}
