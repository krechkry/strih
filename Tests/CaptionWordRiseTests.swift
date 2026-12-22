import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import Bombocut

/// Word rise (1.5): each word rises into place on its own time from under a soft edge.
final class CaptionWordRiseTests: XCTestCase {
    private let canvas = CGSize(width: 1080, height: 1920)

    func testCodableRoundTrip() throws {
        var s = CaptionStyle()
        s.anim = .wordRise
        let back = try JSONDecoder().decode(CaptionStyle.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.anim, .wordRise)
        XCTAssertEqual(CaptionAnim(rawValue: "wordRise"), .wordRise)
        XCTAssertEqual(CaptionAnim.wordRise.title, "Word rise")
        // old projects keep theirs
        let old = try JSONDecoder().decode(CaptionStyle.self, from: JSONEncoder().encode(CaptionStyle()))
        XCTAssertEqual(old.anim, CaptionStyle().anim)
    }

    func testCurveStartsFastAndSettles() {
        let e = CaptionRenderer.riseEase
        XCTAssertEqual(e(0), 0, accuracy: 1e-9)
        XCTAssertEqual(e(1), 1, accuracy: 1e-9)
        XCTAssertEqual(e(2), 1, accuracy: 1e-9)
        XCTAssertEqual(e(-1), 0, accuracy: 1e-9)
        // one frame at 30 fps already more than half way, 0.9 within the first third
        XCTAssertGreaterThan(e(1.0 / 30 / CaptionRenderer.riseTime), 0.5)
        XCTAssertGreaterThan(e(0.3), 0.9)
        XCTAssertLessThan(e(0.5), 0.99)
        // always going up, slower and slower
        var last = 0.0, lastStep = 1.0
        for i in 1...60 {
            let v = e(Double(i) / 60)
            XCTAssertGreaterThan(v, last)
            XCTAssertLessThan(v - last, lastStep)
            lastStep = v - last
            last = v
        }
        XCTAssertLessThanOrEqual(CaptionRenderer.riseTime, 0.6)
    }

    private func caps(_ anim: CaptionAnim) -> Captions {
        var style = CaptionStyle()
        style.anim = anim
        style.strokeWidth = 0.4
        let words = [CaptionWord(text: "Ride", start: 0, end: 0.5), CaptionWord(text: "with", start: 1.0, end: 1.4),
                     CaptionWord(text: "us", start: 2.0, end: 2.5)]
        let cue = CaptionCue(start: 0, end: 3, text: "Ride with us", words: words)
        return Captions(language: "en", words: words, cues: [cue], style: style)
    }

    private func ink(_ caps: Captions, at t: Double) throws -> Double {
        CaptionRenderer.shared.clearCache()
        let img = try XCTUnwrap(CaptionRenderer.shared.overlay(caps, at: t, canvas: canvas))
        let cg = try XCTUnwrap(CIContext().createCGImage(img, from: img.extent))
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0
        for i in stride(from: 3, to: px.count, by: 4) { sum += Double(px[i]) }
        return sum / 255
    }

    func testRenderRisesAndSettles() throws {
        let rise = caps(.wordRise)
        let before = try ink(rise, at: 0.9)          // "Ride" only
        let rising = try ink(rise, at: 1.01)         // "with" just started, mostly under the edge
        let settled = try ink(rise, at: 1.7)         // "with" in place
        XCTAssertGreaterThan(rising, before * 0.99)
        XCTAssertLessThan(rising, settled)
        // once in place it looks exactly like Word by word
        let plain = try ink(caps(.words), at: 1.7)
        XCTAssertEqual(settled, plain, accuracy: plain * 0.01)
        // and with no word timings the whole line rises at once and settles
        var noTimes = rise
        noTimes.cues[0].words = []
        XCTAssertLessThan(try ink(noTimes, at: 0.02), try ink(noTimes, at: 1.0))
    }
}
