import AVFoundation
import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import UniformTypeIdentifiers
import XCTest
@testable import Bombocut

/// Animated GIFs (1.5): loop snapping math, frame timing, and the import into a looping movie.
final class GifTests: XCTestCase {
    // MARK: Loop math

    func testLoopEndsInsideTheBlock() {
        // 0.5 s loops at 1x, footage from 0: ends at 0.5, 1.0, 1.5 inside a 2 s block (2.0 is its edge)
        XCTAssertEqual(GifLoop.ends(origin: 0, loop: 0.5, rate: 1, from: 0, to: 2), [0.5, 1.0, 1.5])
        // at 2x speed a loop takes half as long on the timeline
        XCTAssertEqual(GifLoop.ends(origin: 0, loop: 0.5, rate: 2, from: 0, to: 1), [0.25, 0.5, 0.75])
        // footage starting before the block (trimmed head): the ends stay where the loops end
        let e = GifLoop.ends(origin: -0.2, loop: 1, rate: 1, from: 0, to: 2.5)
        XCTAssertEqual(e.count, 2)
        XCTAssertEqual(e[0], 0.8, accuracy: 1e-9)
        XCTAssertEqual(e[1], 1.8, accuracy: 1e-9)
    }

    func testEdgeSnapsToNearestLoopEndOnlyWhenNear() {
        // a tail dragged to 2.93 s lands on the end of the 3rd loop (3.0); at 2.6 it stays put (between marks)
        XCTAssertEqual(GifLoop.snap(2.93, origin: 0, loop: 1, rate: 1, reach: 0.1) ?? -1, 3.0, accuracy: 1e-9)
        XCTAssertNil(GifLoop.snap(2.6, origin: 0, loop: 1, rate: 1, reach: 0.1))
        // a layer that starts at 10 s with its footage from 10 s: loop ends at 10 + k * loop
        XCTAssertEqual(GifLoop.snap(11.52, origin: 10, loop: 0.75, rate: 1, reach: 0.05) ?? -1, 11.5, accuracy: 1e-9)
        // nothing before the footage starts
        XCTAssertNil(GifLoop.snap(-0.5, origin: 0, loop: 1, rate: 1, reach: 0.6))
    }

    func testStartLengthIsWholeLoops() {
        // 0.7 s loop, wanted at least 2 s: 3 loops (2.1 s)
        XCTAssertEqual(GifLoop.startLength(loop: 0.7, atLeast: 2, most: 60), 2.1, accuracy: 1e-9)
        // a loop longer than wanted: one loop
        XCTAssertEqual(GifLoop.startLength(loop: 3.2, atLeast: 2, most: 60), 3.2, accuracy: 1e-9)
        // little room left on the timeline: the whole loops that fit
        XCTAssertEqual(GifLoop.startLength(loop: 0.7, atLeast: 2, most: 1.5), 1.4, accuracy: 1e-9)
        // not even one loop fits: cut at the room left
        XCTAssertEqual(GifLoop.startLength(loop: 3, atLeast: 2, most: 1), 1, accuracy: 1e-9)
    }

    func testRepeatsAboutAMinuteWithinTheFrameBudget() {
        XCTAssertEqual(GifLoop.repeats(loop: 1.5, frames: 15), 40)
        XCTAssertEqual(GifLoop.repeats(loop: 40, frames: 400), 2)            // long GIFs still loop at least twice
        XCTAssertEqual(GifLoop.repeats(loop: 0.5, frames: 100), 40)          // 4000 frames at most
        XCTAssertEqual(GifLoop.repeats(loop: 5, frames: 3000), 1)
    }

    func testTinyDelaysPlayLikeBrowsers() {
        XCTAssertEqual(GifLoop.playedDelay(nil), 0.1)
        XCTAssertEqual(GifLoop.playedDelay(0), 0.1)
        XCTAssertEqual(GifLoop.playedDelay(0.01), 0.1)
        XCTAssertEqual(GifLoop.playedDelay(0.04), 0.04)
    }

    // MARK: Projects

    func testOldProjectsHaveNoLoopAndNewOnesKeepIt() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        XCTAssertNil(try roundTrip(c).loop)
        c.loop = 0.8
        XCTAssertEqual(try roundTrip(c).loop, 0.8)
        XCTAssertEqual(c.gifLoop, 0.8)
        c.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 1, v: 2)]
        XCTAssertNil(c.gifLoop)   // a speed curve: no loop marks

        // a GIF layer from before 1.5 (a picture) stays a picture
        let old = Overlay(kind: .image(file: "x.gif"), start: 0, duration: 3)
        let back = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(back.kind, .image(file: "x.gif"))
        XCTAssertNil(back.loop)
        XCTAssertNil(back.gifLoop)

        var o = Overlay(kind: .video(file: "g.mov", sourceDuration: 60, inPoint: 1.2), start: 5, duration: 3)
        o.loop = 0.6
        o.speed = 2
        XCTAssertEqual(o.footageOrigin, 4.4, accuracy: 1e-9)
        let o2 = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(o2.loop, 0.6)
        XCTAssertEqual(o2.title, "GIF")
    }

    private func roundTrip(_ c: Clip) throws -> Clip {
        try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
    }

    // MARK: Import

    /// A 3-frame GIF (0.1, 0.2, 0.3 s), the middle frame see-through.
    private func makeGif() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).gif")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 3, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let colors: [UIColor] = [.red, .clear, .blue]
        for (i, color) in colors.enumerated() {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let img = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30), format: format).image { ctx in
                color.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            }
            let props = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1 * Double(i + 1)]]
            CGImageDestinationAddImage(dest, img.cgImage!, props as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    func testGifFramesAndDelaysAreRead() throws {
        let url = try makeGif()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(GifVideo.isAnimated(url))
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let d = GifVideo.delays(src)
        XCTAssertEqual(d.count, 3)
        XCTAssertEqual(d.reduce(0, +), 0.6, accuracy: 0.011)
    }

    func testOneFrameGifStaysAPicture() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 1, nil))
        let img = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        CGImageDestinationAddImage(dest, img.cgImage!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        XCTAssertFalse(GifVideo.isAnimated(url))
    }

    func testGifBecomesALoopingMovieAndClip() async throws {
        let url = try makeGif()
        defer { try? FileManager.default.removeItem(at: url) }
        let made = try await GifVideo.make(from: url)
        defer { try? FileManager.default.removeItem(at: made.url) }
        XCTAssertEqual(made.loop, 0.6, accuracy: 0.011)
        XCTAssertEqual(made.size, CGSize(width: 40, height: 30))
        let info = try await Media.probe(made.url)
        // about a minute of loops
        let loops = info.duration / made.loop
        XCTAssertEqual(loops, (loops).rounded(), accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(info.duration, 59.5)
        // the clip starts as whole loops, at least as long as a photo starts
        let c = Media.gifClip(made, duration: info.duration)
        XCTAssertEqual(c.loop ?? 0, made.loop, accuracy: 1e-9)
        let n = c.duration / made.loop
        XCTAssertEqual(n, n.rounded(), accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(c.duration + 1e-6, min(Defaults.stillLength, info.duration))
        XCTAssertFalse(c.still)
    }
}
