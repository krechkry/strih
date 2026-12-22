import CoreGraphics
import XCTest
@testable import Bombocut

/// Bombo stickers (1.5): the same picture for the same moment (preview = export), they move, take their color,
/// and old projects are not touched.
final class StickerTests: XCTestCase {
    private func pixels(_ img: CGImage) -> [UInt8] {
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    func testIdsRoundTrip() {
        XCTAssertEqual(Sticker.all.count, Meme.allCases.count + 3 + BasicGif.allCases.count)   // + the basics (iOS 1.5.2 34)
        XCTAssertEqual(Set(Sticker.all.map(\.id)).count, Sticker.all.count)
        for s in Sticker.all { XCTAssertEqual(Sticker(id: s.id), s) }
        XCTAssertNil(Sticker(id: "meme.nothing"))
    }

    func testEveryStickerDrawsSomethingSeeThroughAround() throws {
        for s in Sticker.all {
            let img = try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: 0.5, side: 96), s.id)
            let p = pixels(img)
            // the highlighter swipe is see-through on purpose (half opaque, iOS 1.5.2 38)
            let solid: UInt8 = s == .basic(.highlighter) ? 100 : 200
            let opaque = stride(from: 3, to: p.count, by: 4).filter { p[$0] > solid }.count
            let clear = stride(from: 3, to: p.count, by: 4).filter { p[$0] == 0 }.count
            XCTAssertGreaterThan(opaque, 96 * 96 / 50, "\(s.id) draws nothing")
            XCTAssertGreaterThan(clear, 96 * 96 / 20, "\(s.id) has no see-through background")
        }
    }

    func testSameMomentSamePicture() throws {
        for s in Sticker.all {
            let a = try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: 1.234, side: 64))
            let b = try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: 1.234, side: 64))
            XCTAssertEqual(pixels(a), pixels(b), s.id)
        }
    }

    func testTheyMove() throws {
        // every sticker looks different at some moment within 3 s (none is a still picture)
        for s in Sticker.all {
            let first = pixels(try XCTUnwrap(StickerRenderer.cgImage(s, color: .lime, t: 0, side: 64)))
            let moved = stride(from: 0.1, through: 3, by: 0.1).contains { t in
                pixels(StickerRenderer.cgImage(s, color: .lime, t: t, side: 64)!) != first
            }
            XCTAssertTrue(moved, "\(s.id) never moves")
        }
    }

    func testTakesItsColor() throws {
        let red = RGBA(r: 1, g: 0, b: 0)
        let p = pixels(try XCTUnwrap(StickerRenderer.cgImage(.meme(.deadpan), color: red, t: 0, side: 96)))
        // the solid parts are red, nothing lime
        let solid = stride(from: 0, to: p.count, by: 4).filter { p[$0 + 3] == 255 }
        XCTAssertFalse(solid.isEmpty)
        for i in solid { XCTAssertGreaterThan(p[i], 240); XCTAssertLessThan(p[i + 1], 15) }
    }

    func testStickerLayerSavesAndOldLayersStay() throws {
        var o = Overlay(kind: .sticker("meme.deadpan", color: .lime), start: 1, duration: 3)
        o.aspect = 1
        let back = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.kind, .sticker("meme.deadpan", color: .lime))
        XCTAssertTrue(back.kind.isSticker)
        XCTAssertNil(back.kind.mediaFile)
        XCTAssertEqual(back.title, "The green guy")
        // a project from before has no stickers and decodes as it was
        for old in [OverlayKind.text("Hi"), .image(file: "a.png"), .video(file: "v.mov", sourceDuration: 3, inPoint: 0), .adjustment] {
            let k = try JSONDecoder().decode(OverlayKind.self, from: JSONEncoder().encode(old))
            XCTAssertEqual(k, old)
            XCTAssertFalse(k.isSticker)
        }
    }
}
