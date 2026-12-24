import CoreGraphics
import ImageIO
import XCTest
@testable import Bombocut

/// GIFs made on this Mac, and how things come and go.
final class OwnGifTests: XCTestCase {
    private func picture(_ w: Int, _ h: Int, _ r: CGFloat) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: r, green: 0.4, blue: 0.2, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()!
    }
    private func file(_ i: CGImage) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, i, nil)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return u
    }

    func testPicturesTakeTurnsInOneFrame() async throws {
        let some = try [picture(200, 100, 1), picture(100, 200, 0.5), picture(150, 150, 0)].map(file)
        defer { for u in some { try? FileManager.default.removeItem(at: u) } }
        let d = try await OwnGif.pictures(some, each: 0.3, cut: nil), src = try XCTUnwrap(CGImageSourceCreateWithData(d as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(src), 3)
        let all = (0..<3).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) }
        XCTAssertEqual(Set(all.map(\.width)), [200])
        XCTAssertEqual(Set(all.map(\.height)), [200])
        for t in GifVideo.delays(src) { XCTAssertEqual(t, 0.3, accuracy: 0.02) }
        let u = try OwnGif.file(d, name: "a/b: c")
        defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        XCTAssertEqual(u.lastPathComponent, "a-b- c.png")
        XCTAssertTrue(GifVideo.isAnimated(u))
    }

    func testOnePictureIsAStickerThatLasts() async throws {
        let one = try file(picture(80, 60, 1))
        defer { try? FileManager.default.removeItem(at: one) }
        let c = try await OwnGif.clip(OwnGif.pictures([one], each: 0.5, cut: nil))
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(c.mediaFile)) }
        XCTAssertNotNil(c.loop)
        XCTAssertGreaterThan(c.duration, 1)
        XCTAssertEqual(try XCTUnwrap(c.aspect), 80.0 / 60, accuracy: 0.05)
    }

    func testAPictureThatIsMissingSaysSo() async {
        do { _ = try await OwnGif.pictures([URL(fileURLWithPath: "/nowhere/x.png")], each: 0.5, cut: nil); XCTFail("it can't be") } catch { XCTAssertTrue("\(error)".contains("x.png")) }
    }

    // MARK: Coming and going

    func testInAndOut() throws {
        var p = EditTests.doc().project
        var a = AnimPair()
        (a.inAnim, a.inDur, a.outAnim) = (.fade, 0.8, .zoomOut)
        try p.apply(.moves(of: p.clips[0].id, a))
        XCTAssertEqual(p.clips[0].anim, a)
        let text = try XCTUnwrap(p.overlays.first { $0.isText }).id
        try p.apply(.moves(of: text, a))
        XCTAssertEqual(p.overlays.first { $0.id == text }?.anim, a)
        // an adjustment layer has nothing that could move
        try p.apply(.layer(new: UUID(), over: p.named(2...5)!))
        let layer = p.overlays.first { $0.isAdjustment }!.id
        try p.apply(.moves(of: layer, a))
        XCTAssertEqual(p.overlays.first { $0.id == layer }?.anim.outAnim, .fade)
        // a whole Stack comes and goes as one, its clips stay as they are
        let stack = UUID()
        try p.edit(settled: true) { q in try q.stackUp([q.clips[0].id, q.clips[1].id], id: stack) }
        let was = p.clips.map(\.anim)
        try p.apply(.moves(of: stack, a))
        XCTAssertEqual(p.stacks.first { $0.id == stack }?.anim, a)
        XCTAssertEqual(p.clips.map(\.anim), was)
        a.inDur = -1
        XCTAssertThrowsError(try p.apply(.moves(of: text, a)))
    }
}
