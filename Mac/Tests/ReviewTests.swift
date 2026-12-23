import AVFoundation
import XCTest
@testable import Bombocut

/// The self check before a video is handed in, and the edges of words.
@MainActor
final class ReviewTests: XCTestCase {
    /// Quiet, 0.1 s steps loud where words are.
    private func levels(_ loud: [(Double, Double)], _ length: Double) -> [Float] {
        (0..<Int(length * 100)).map { k in loud.contains { Double(k) / 100 >= $0.0 - 0.001 && Double(k) / 100 < $0.1 - 0.001 } ? -15 : -60 }
    }

    func testWordEdgesComeFromTheSound() {
        let l = levels([(1.0, 1.8), (2.5, 3.4)], 4)
        // as the model gives them: early, in steps of 0.08 s
        let w = [Spoken.Word(text: "Ahoj", from: 0.88, to: 1.2), .init(text: "lidi", from: 1.28, to: 1.92), .init(text: "běžíme", from: 2.32, to: 3.2)]
        let s = Edges.settle(w, l)
        XCTAssertEqual(s.map(\.text), ["Ahoj", "lidi", "běžíme"])
        XCTAssertEqual(s[0].from, 1.0, accuracy: 0.011)
        XCTAssertEqual(s[0].to, s[1].from, accuracy: 0.06)
        XCTAssertEqual(s[1].from, 1.37, accuracy: 0.011)
        XCTAssertEqual(s[1].to, 1.8, accuracy: 0.011)
        XCTAssertEqual(s[2].from, 2.5, accuracy: 0.011)
        XCTAssertEqual(s[2].to, 3.4, accuracy: 0.16)
        // a noisy street says nothing, the words only move by what the model is early
        let noisy = Edges.settle(w, [Float](repeating: -20, count: 400))
        XCTAssertEqual(noisy[2].from, 2.41, accuracy: 0.001)
        XCTAssertTrue(zip(noisy, noisy.dropFirst()).allSatisfy { $0.to <= $1.from + 0.001 })
    }

    /// The first word after a silence stamped inside it (that is how "Ahoj" once stayed in a video it was cut from).
    func testAWordStampedInTheSilenceBeforeIt() {
        var l = levels([(1.66, 2.33), (2.6, 3)], 4)
        for k in 199...201 { l[k] = -45 }
        let w = [Spoken.Word(text: "Ahoj,", from: 1.12, to: 1.52), .init(text: "zdravíme", from: 1.76, to: 2.24), .init(text: "vás", from: 2.5, to: 2.9)]
        let s = Edges.settle(w, l)
        XCTAssertEqual(s[0].from, 1.66, accuracy: 0.011)
        XCTAssertEqual(s[0].to, 2.0, accuracy: 0.03)
        XCTAssertEqual(s[1].from, 2.0, accuracy: 0.03)
        XCTAssertEqual(s[1].to, 2.33, accuracy: 0.011)
        XCTAssertEqual(s[2].from, 2.6, accuracy: 0.011)
        // nothing is heard between the silence and the next word: a quiet word stays where the model heard it
        let quiet = Edges.settle([w[0], .init(text: "zdravíme", from: 1.6, to: 2.24)], l)
        XCTAssertLessThan(quiet[0].from, 1.3)
    }

    /// A word cut out by half is still heard, and the captions don't have it.
    func testAWordLeftAtACut() {
        func heard(_ s: String, _ from: Double) -> [Spoken.Word] { s.split(separator: " ").enumerated().map { .init(text: String($0.element), from: from + Double($0.offset) * 0.4, to: from + Double($0.offset) * 0.4 + 0.35) } }
        func lines(_ s: String, _ from: Double) -> [CaptionWord] { s.split(separator: " ").enumerated().map { .init(text: String($0.element), start: from + Double($0.offset) * 0.4, end: from + Double($0.offset) * 0.4 + 0.35) } }
        let clips = [(from: 0.0, to: 2.0), (from: 2.0, to: 4.0)]
        XCTAssertEqual(Review.leftovers(heard("Ahoj, zdravíme vás", 0) + heard("jdeme běhat spolu", 2.1), lines("zdravíme vás", 0.4) + lines("jdeme běhat", 2.1), clips), ["\"Ahoj,\" at 0.00", "\"spolu\" at 2.90"])
        // a name heard in another way is not a word too many
        XCTAssertEqual(Review.leftovers(heard("s Lovem běháme", 0), lines("Sloven běháme", 0.2), clips), [])
        XCTAssertEqual(Review.leftovers([], lines("Sloven běháme", 0.2), clips), [])
    }

    func testACutGoesToTheQuietestMoment() {
        var l = levels([(0, 4)], 4)
        l[203] = -40; l[204] = -42; l[205] = -40
        XCTAssertEqual(Edges.quiet(l, near: 2.0, 1.95, 2.1), 2.04, accuracy: 0.011)
        // quiet already: stays where it was wanted
        XCTAssertEqual(Edges.quiet(levels([(0, 1), (2, 3)], 3), near: 1.85, 1.2, 1.95), 1.85, accuracy: 0.001)
        XCTAssertEqual(Edges.quiet([], near: 1, 0.5, 2), 1)
    }

    func testCaptionsOutsideThePicture() throws {
        var d = EditTests.doc()
        XCTAssertEqual(Review.captions(d.project, d).filter { $0.contains("out of the picture") }, [])
        var s = d.project.captionTracks[0].style
        s.y = 1.02
        try d.perform([.captionStyle(track: 0, s, template: nil)], what: "dolů")
        XCTAssertFalse(Review.captions(d.project, d).filter { $0.contains("out of the picture") }.isEmpty)
        s.y = 0.93
        try d.perform([.captionStyle(track: 0, s, template: nil)], what: "nízko")
        XCTAssertTrue(Review.captions(d.project, d).contains { $0.contains("under the buttons") }, "\(Review.captions(d.project, d))")
        s.y = 0.6
        let line = d.project.captionTracks[0].cues[0].id
        try d.perform([.captionStyle(track: 0, s, template: nil), .deleteCaption(line: line)], what: "míň")
        XCTAssertTrue(Review.captions(d.project, d).contains { $0.contains("said without a caption: c1 from \"slovo0\" (5 words)") }, "\(Review.captions(d.project, d))")
    }

    func testTheTimelineAgainstTheBrief() async throws {
        var d = EditTests.doc()
        var found = await Review.timeline(d.project, d, length: 30)
        XCTAssertFalse(found.contains { $0.contains("it should be") })
        found = await Review.timeline(d.project, d, length: 90)
        XCTAssertTrue(found.contains("the video is 30.00 s long, it should be 90.00 s"), "\(found)")
        let new = UUID()
        try d.perform([.insert(media: "a.mov", from: 2, to: 6, length: 40, after: nil, new: new)], what: "znovu")
        found = await Review.timeline(d.project, d)
        XCTAssertTrue(found.contains { $0.contains("the same picture as") }, "\(found)")
    }

    /// The finished file: two seconds of picture, then black and silence.
    func testTheFinishedFile() async throws {
        var p = Project(name: "Kontrola")
        p.canvas = Canvas()
        var c = Clip(mediaFile: try await AssistantTests.movie(), sourceDuration: 8)
        c.outPoint = 3
        c.fill = true
        p.clips = [c]
        var set = ExportSettings(width: 180, height: 320, fps: 25, hevc: false)
        set.bitrateMbps = 2
        let good = try await Drawing.turn { try await Exporter().export(project: p, settings: set, progress: { _ in }) }
        let ok = await Review.file(good, p)
        // (one color a second: the picture really stands still, everything else is fine)
        XCTAssertEqual(ok.wrong.filter { !$0.contains("stands still") }, [])
        XCTAssertTrue(ok.wrong.contains { $0.contains("stands still") })
        XCTAssertTrue(ok.measured.contains("LUFS"))
        var dark = Effects()
        dark.exposure = -5
        p.clips[0].effects = dark
        p.clips[0].filter = nil
        p.clips[0].volume = 0
        let bad = await Review.file(try await Drawing.turn { try await Exporter().export(project: p, settings: set, progress: { _ in }) }, { var q = p; q.clips[0].outPoint = 5; return q }())
        XCTAssertTrue(bad.wrong.contains { $0.contains("the timeline 5.00 s") }, "\(bad)")
    }

    func testAlike() {
        XCTAssertTrue(Review.alike("kilometru", "kilometry"))
        XCTAssertTrue(Review.alike("skechers", "skechers"))
        XCTAssertFalse(Review.alike("ano", "ale"))
        XCTAssertFalse(Review.alike("klub", "kruh"))
    }
}
