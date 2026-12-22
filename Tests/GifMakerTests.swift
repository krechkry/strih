import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import XCTest
@testable import Bombocut

/// Create your own GIF (iOS 1.5 26): the part's frames, the crop to where the subject is, the animated PNG.
final class GifMakerTests: XCTestCase {
    /// A see-through frame with an opaque square at `r` (y down).
    private func frame(_ r: CGRect, size: CGSize = CGSize(width: 100, height: 80)) -> CGImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = false
        return UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            UIColor.red.setFill()
            ctx.fill(r)
        }.cgImage!
    }

    func testTimes() {
        XCTAssertEqual(GifMaker.times(start: 2, length: 1).count, 15)
        XCTAssertEqual(GifMaker.times(start: 2, length: 1).first, 2)
        XCTAssertEqual(GifMaker.times(start: 0, length: 60).count, Int(GifMaker.maxLength * GifMaker.fps))
        XCTAssertEqual(GifMaker.times(start: 0, length: 0).count, 1)
    }

    func testBoxCoversTheSubjectInEveryFrame() {
        XCTAssertEqual(GifMaker.opaqueBox(frame(CGRect(x: 10, y: 5, width: 20, height: 30))), CGRect(x: 10, y: 5, width: 20, height: 30))
        XCTAssertNil(GifMaker.opaqueBox(frame(.zero)))
        let box = GifMaker.subjectBox([frame(CGRect(x: 10, y: 5, width: 20, height: 30)), frame(.zero),
                                       frame(CGRect(x: 50, y: 40, width: 10, height: 10))])
        XCTAssertNotNil(box)
        XCTAssertTrue(box!.contains(CGRect(x: 10, y: 5, width: 50, height: 45)))
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 100, height: 80).contains(box!))
        XCTAssertNil(GifMaker.subjectBox([frame(.zero), frame(.zero)]))
    }

    func testAnimatedPNGLoopsAndPlaysLikeAGif() throws {
        let frames = (0..<4).map { frame(CGRect(x: 10 * $0, y: 0, width: 10, height: 10)) }
        let data = try XCTUnwrap(GifMaker.apng(frames, delay: 1 / GifMaker.fps))
        let src = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(src), 4)
        XCTAssertEqual(GifVideo.delays(src).reduce(0, +), 4 / GifMaker.fps, accuracy: 0.02)
        // kept in Mine as a PNG that GifVideo takes as animated
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("made-\(UUID().uuidString).png")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(GifVideo.isAnimated(url))
        // see-through where nothing was
        let first = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertTrue(first.alphaInfo != .none && first.alphaInfo != .noneSkipLast && first.alphaInfo != .noneSkipFirst)
    }
}
