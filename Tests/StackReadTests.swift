import CoreGraphics
import XCTest
@testable import Bombocut

/// A Stack of trimmed clips is measured and tracked to its very end. Its picture ends a few ticks before its time does,
/// and asking for those read nothing at all: "The operation couldn't be completed" (iOS 1.6 08).
final class StackReadTests: XCTestCase {
    func testTrimmedClips() async throws {
        Paths.ensure()
        let c = try XCTUnwrap(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for i in 0..<40 {
            c.setFillColor(CGColor(red: CGFloat(i % 7) / 7, green: CGFloat(i % 5) / 5, blue: CGFloat(i % 3) / 3, alpha: 1))
            c.fill(CGRect(x: i * 37 % 300, y: i * 23 % 160, width: 24, height: 18))
        }
        let file = try await StillVideo.make(from: try XCTUnwrap(c.makeImage())).lastPathComponent
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }
        for count in [1, 2, 5] {
            var p = Project(name: "Stack")
            p.canvas = Canvas(ratioW: 16, ratioH: 9)
            p.clips = (0..<count).map { i in
                var c = Clip(mediaFile: file, sourceDuration: 3)
                (c.inPoint, c.outPoint) = (0.1, 0.7 + Double(i) * 0.1)
                return c
            }
            p.stacks = [ClipStack(clipIDs: p.clips.map(\.id))]
            let t = try XCTUnwrap(p.stackTime(p.stacks[0])), length = t.end - t.start, stack = Analyzer.Source.stack(p, p.stacks[0].id)
            let m = try await Analyzer.cameraMotion(stack, from: 0, to: length, progress: { _ in }, isCancelled: { false })
            XCTAssertEqual(Double(try XCTUnwrap(m.frames).t.count), length * 30, accuracy: 2, "\(count) clips")
            _ = try await Analyzer.frame(stack, at: length - 0.05)
        }
    }
}
