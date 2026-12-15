import XCTest
import CoreImage
@testable import Bombocut

/// Low Quality (iOS 1.5 17): saved with the clip and the layer, old projects still open, texts take it, the blocks are
/// measured on the canvas (a layer matches the clip), see-through parts stay see-through, HDR keeps its highlights,
/// and the same frame always looks the same (preview = export).
final class LowQualityTests: XCTestCase {
    private let ctx = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    private func rgba(_ img: CIImage, _ rect: CGRect) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: Int(rect.width) * Int(rect.height) * 4)
        ctx.render(img, toBitmap: &px, rowBytes: Int(rect.width) * 4, bounds: rect, format: .RGBA8, colorSpace: nil)
        return px
    }

    private func gradient(_ rect: CGRect) -> CIImage {
        CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: rect.width, y: rect.height),
            "inputColor0": CIColor(red: 0.1, green: 0.3, blue: 0.8), "inputColor1": CIColor(red: 0.9, green: 0.7, blue: 0.2),
        ])!.outputImage!.cropped(to: rect)
    }

    func testSavedAndLoaded() throws {
        var c = Clip(mediaFile: "a.mp4", sourceDuration: 5)
        var fx = ClipFX.factory(.lowQuality)
        fx.lowQuality?.pixelation = 0.9
        fx.lowQuality?.noise = 0
        c.fxs = [fx, ClipFX.factory(.cameraShake)]
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.fxs, c.fxs)
        XCTAssertEqual(back.fxs.first?.lowQualitySettings.pixelation, 0.9)
        // a partial save falls back to the factory settings, a broken value too
        let part = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"lowQuality","lowQuality":{"blur":0.1,"sharpen":"x"}}"#.utf8))
        XCTAssertEqual(part.lowQualitySettings.blur, 0.1)
        XCTAssertEqual(part.lowQualitySettings.sharpen, LowQualityFX().sharpen)
        XCTAssertEqual(part.lowQualitySettings.pixelation, LowQualityFX().pixelation)
        // an older effect without the new key still opens
        let old = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"dadcam","dadcam":{}}"#.utf8))
        XCTAssertNil(old.lowQuality)
        XCTAssertEqual(FXKind.lowQuality.title, "Low Quality")
        XCTAssertEqual(ClipFX.factory(.lowQuality).lowQuality, LowQualityFX())
    }

    /// Krystof's case: a text over toy camera footage takes it (and every other layer with a picture).
    func testTextsAndLayersTakeIt() {
        XCTAssertTrue(FXKind.lowQuality.fits(Overlay(kind: .text("Hi"), start: 0, duration: 1)))
        XCTAssertTrue(FXKind.lowQuality.fits(Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)))
        // an adjustment layer takes it too since iOS 1.5 24: on everything under it
        XCTAssertTrue(FXKind.lowQuality.fits(Overlay(kind: .adjustment, start: 0, duration: 1)))
        var t = Overlay(kind: .text("Hi"), start: 0, duration: 1)
        t.fx = ClipFX.factory(.lowQuality)
        XCTAssertEqual(t.shownFXs.map(\.kind), [.lowQuality])
        XCTAssertTrue(FXKind.library.contains(.lowQuality))
    }

    func testNumbers() {
        XCTAssertEqual(LowQualityLook.lines(0), 1080, accuracy: 1e-9)
        XCTAssertEqual(LowQualityLook.lines(1), 48, accuracy: 1e-9)
        XCTAssertGreaterThan(LowQualityLook.lines(0.3), LowQualityLook.lines(0.7))
        XCTAssertEqual(LowQualityLook.workScale(pixelation: 0, short: 2160), 1)
        XCTAssertEqual(LowQualityLook.workScale(pixelation: 1, short: 1080), 48.0 / 1080, accuracy: 1e-9)
        XCTAssertEqual(LowQualityLook.workScale(pixelation: 1, short: 30), 1)   // never blown up
        XCTAssertEqual(LowQualityLook.workScale(pixelation: .nan, short: 1080), 1)
        XCTAssertEqual(LowQualityLook.levels(0), 64)
        XCTAssertEqual(LowQualityLook.levels(1), 5)
        XCTAssertEqual(LowQualityLook.saturation(0), 1)
        XCTAssertGreaterThan(LowQualityLook.saturation(1), 0.3)
        var off = LowQualityFX()
        off.pixelation = 0; off.colorLoss = 0; off.blur = 0; off.sharpen = 0; off.noise = 0
        XCTAssertTrue(off.isOff)
        XCTAssertFalse(LowQualityFX().isOff)
    }

    /// Full pixelation on a 480x270 frame: 48 lines, so blocks of about 5.6 pixels, each one color.
    func testPixelationMakesBlocks() {
        let size = CGSize(width: 480, height: 270)
        let rect = CGRect(origin: .zero, size: size)
        var q = LowQualityFX()
        q.pixelation = 1; q.colorLoss = 0; q.blur = 0; q.sharpen = 0; q.noise = 0
        let out = LowQualityRenderer.render(gradient(rect), q, at: 0, size: size)
        XCTAssertEqual(out.extent, rect)
        let row = rgba(out, CGRect(x: 0, y: 100, width: 480, height: 1))
        var changes = 0
        for x in 1..<480 where row[x * 4] != row[(x - 1) * 4] || row[x * 4 + 2] != row[(x - 1) * 4 + 2] { changes += 1 }
        // 480 / (270 / 48) = about 85 blocks across, so at most that many steps (a smooth gradient has one per pixel)
        XCTAssertLessThanOrEqual(changes, 90)
        XCTAssertGreaterThan(changes, 40)
    }

    /// A layer's blocks match the clip's: the same `short` gives the same block size on a small picture.
    func testLayerBlocksMatchTheCanvas() {
        var q = LowQualityFX()
        q.pixelation = 1; q.colorLoss = 0; q.blur = 0; q.sharpen = 0; q.noise = 0
        // a 240 pixel wide layer drawn at canvas size on a 1080 line canvas: 48 lines → 22.5 px blocks, about 11 steps
        let rect = CGRect(x: 0, y: 0, width: 240, height: 120)
        let out = LowQualityRenderer.render(gradient(rect), q, at: 0, size: rect.size, short: 1080, layer: true)
        XCTAssertEqual(out.extent, rect)
        let row = rgba(out, CGRect(x: 0, y: 60, width: 240, height: 1))
        var changes = 0
        for x in 1..<240 where row[x * 4] != row[(x - 1) * 4] { changes += 1 }
        XCTAssertLessThanOrEqual(changes, 12)
    }

    /// A text's see-through parts stay see-through (the letters get blocky edges, no box around them).
    func testLayerStaysSeeThrough() {
        let size = CGSize(width: 200, height: 100)
        let rect = CGRect(origin: .zero, size: size)
        let letter = CIImage(color: .white).cropped(to: CGRect(x: 80, y: 30, width: 40, height: 40))
            .composited(over: CIImage(color: .clear).cropped(to: rect))
        let out = LowQualityRenderer.render(letter, LowQualityFX(), at: 0.4, size: size, short: 1080, layer: true)
        let far = rgba(out, CGRect(x: 5, y: 5, width: 20, height: 20))
        XCTAssertEqual(stride(from: 3, to: far.count, by: 4).map { far[$0] }.max(), 0)
        let middle = rgba(out, CGRect(x: 98, y: 48, width: 4, height: 4))
        XCTAssertGreaterThan(middle[3], 200)
    }

    /// HDR: the export works on the encoded HLG picture (0...1, highlights near the top), so a near white highlight
    /// stays near white with the color loss on (the washed out look doesn't take the HDR highlights away).
    func testHighlightsStayBright() {
        let size = CGSize(width: 160, height: 90)
        let rect = CGRect(origin: .zero, size: size)
        var q = LowQualityFX()
        q.noise = 0; q.sharpen = 0; q.colorLoss = 0.3
        func value(_ v: CGFloat) -> Float {
            let img = CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: rect)
            var px = [Float](repeating: 0, count: 4)
            ctx.render(LowQualityRenderer.render(img, q, at: 0, size: size), toBitmap: &px, rowBytes: 16,
                       bounds: CGRect(x: 80, y: 45, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            return px[0]
        }
        XCTAssertGreaterThan(value(0.97), 0.88)
        XCTAssertLessThanOrEqual(value(0.97), 1.001)
        XCTAssertGreaterThan(value(0.97), value(0.8))
    }

    /// Preview = export: the same frame renders the same; with every control at 0 the picture is untouched.
    func testRepeatableAndOff() {
        let size = CGSize(width: 320, height: 180)
        let rect = CGRect(origin: .zero, size: size)
        let img = gradient(rect)
        let a = rgba(LowQualityRenderer.render(img, LowQualityFX(), at: 1.3, size: size), rect)
        let b = rgba(LowQualityRenderer.render(img, LowQualityFX(), at: 1.3, size: size), rect)
        XCTAssertEqual(a, b)
        var off = LowQualityFX()
        off.pixelation = 0; off.colorLoss = 0; off.blur = 0; off.sharpen = 0; off.noise = 0
        XCTAssertEqual(rgba(LowQualityRenderer.render(img, off, at: 1.3, size: size), rect), rgba(img, rect))
    }
}
