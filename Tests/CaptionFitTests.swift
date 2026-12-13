import XCTest
@testable import Bombocut

/// Captions for one short clip: the words and lines stay inside the clip (TestFlight 1.4.1: the first word went
/// missing and the line ran past the end of a half-second clip).
final class CaptionFitTests: XCTestCase {
    private let clip: ClosedRange<Double> = 75.0...75.5

    func testAWordStampedJustBeforeTheClipStaysAndMovesIn() {
        // the model put "Preset" a little early: its middle (74.98) is before the clip, it used to be dropped
        let words = [CaptionWord(text: "Preset", start: 74.86, end: 75.1),
                     CaptionWord(text: "Brainrot", start: 75.15, end: 75.45)]
        let out = CaptionFit.words(words, into: [clip])
        XCTAssertEqual(out.map(\.text), ["Preset", "Brainrot"])
        XCTAssertEqual(out[0].start, 75.0, accuracy: 0.0001)
        XCTAssertEqual(out[0].end, 75.1, accuracy: 0.0001)
        XCTAssertEqual(out[1].end, 75.45, accuracy: 0.0001)
    }

    func testAWordFarFromTheClipGoes() {
        let words = [CaptionWord(text: "mimo", start: 70, end: 70.3),
                     CaptionWord(text: "tady", start: 75.1, end: 75.3)]
        XCTAssertEqual(CaptionFit.words(words, into: [clip]).map(\.text), ["tady"])
    }

    func testTheLineEndsWithTheClip() {
        var s = CaptionStyle()
        s.lines = 2
        s.maxChars = 34
        let words = [CaptionWord(text: "Brain", start: 75.05, end: 75.25),
                     CaptionWord(text: "rot", start: 75.28, end: 75.45)]
        var caps = Captions(language: "cs", words: words, cues: [], style: s, templateID: nil)
        caps.recut()
        // the readable tail and the minimum length (a second for two lines) run past the half-second clip
        XCTAssertGreaterThan(caps.cues.last!.end, clip.upperBound)
        let fit = CaptionFit.cues(caps.cues, into: [clip])
        XCTAssertEqual(fit.first!.start, 75.05, accuracy: 0.0001)
        XCTAssertEqual(fit.last!.end, clip.upperBound, accuracy: 0.0001)
    }

    func testClipsSideBySideAreOneStretch() {
        let rs = CaptionFit.merged([2.0...3.0, 0.0...1.0, 1.0...2.0, 5.0...6.0])
        XCTAssertEqual(rs, [0.0...3.0, 5.0...6.0])
        // a line across two clips next to each other keeps its full length
        let cue = CaptionCue(start: 0.8, end: 1.6, text: "a b",
                             words: [CaptionWord(text: "a", start: 0.8, end: 0.95), CaptionWord(text: "b", start: 1.1, end: 1.4)])
        let fit = CaptionFit.cues([cue], into: [0.0...1.0, 1.0...2.0])
        XCTAssertEqual(fit[0].start, 0.8, accuracy: 0.0001)
        XCTAssertEqual(fit[0].end, 1.6, accuracy: 0.0001)
    }
}
