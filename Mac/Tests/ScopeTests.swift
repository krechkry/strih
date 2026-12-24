import XCTest
@testable import Bombocut

/// What is picked, then the marked stretch, otherwise everything. And captions made only for a part of the video.
final class ScopeTests: XCTestCase {
    private func word(_ t: String, _ a: Double, _ b: Double) -> CaptionWord { CaptionWord(text: t, start: a, end: b) }
    /// The same words as in the test project, written differently: what a second listening brings.
    private func heard(_ from: Int, _ to: Int, shift: Double = 0) -> [CaptionWord] {
        (from..<to).map { word("nove\($0)", Double($0) + 0.2 + shift, Double($0) + 0.8 + shift) }
    }
    private func clean(_ c: Captions, _ line: UInt = #line) {
        for (a, b) in zip(c.cues, c.cues.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.001, "\(a.text) | \(b.text)", line: line) }
        for q in c.cues { XCTAssertGreaterThan(q.end, q.start, q.text, line: line); XCTAssertFalse(q.text.isEmpty, line: line) }
        XCTAssertEqual(Set(c.cues.map(\.id)).count, c.cues.count, "two lines with one id", line: line)
        XCTAssertEqual(c.words, c.words.sorted { $0.start < $1.start }, line: line)
    }

    // MARK: The rule

    func testRule() {
        let p = EditTests.doc().project, one: Set = [p.clips[0].id]
        XCTAssertEqual(Scope.rule(picked: one, marked: 2...5, in: p), .picked(one))
        XCTAssertEqual(Scope.rule(picked: [], marked: 2...5, in: p), .part(2...5))
        XCTAssertEqual(Scope.rule(picked: [], marked: nil, in: p), .all)
        // only as far as the video goes, and nothing past its end
        XCTAssertEqual(Scope.rule(picked: [], marked: 25...50, in: p), .part(25...30))
        XCTAssertEqual(Scope.rule(picked: [], marked: 31...50, in: p), .all)
        XCTAssertEqual(Scope.rule(picked: [], marked: 5...5, in: p), .all)
    }

    func testWhatLiesInIt() {
        let p = EditTests.doc().project, c = p.clips.map(\.id), title = p.overlays[0].id, music = p.audio[0].id
        XCTAssertEqual(p.things(in: 2...5), [c[0], music])
        // to the edge of a clip and a frame over it: the next one isn't meant
        XCTAssertEqual(p.things(in: 2...10.04), [c[0], music])
        XCTAssertEqual(p.things(in: 9...13), [c[0], c[1], title, music])
        XCTAssertEqual(p.places(of: [c[0], c[1]]), [0...20], "next to each other, one stretch")
        XCTAssertEqual(p.places(of: [c[0], c[2]]), [0...10, 20...30])
        XCTAssertEqual(p.stretches(.all), [0...30])
    }

    func testWithoutWhatWentOut() {
        XCTAssertEqual((10.0...20.0).without([12...14, 18...19]), 10...17)
        XCTAssertEqual((10.0...20.0).without([2...4]), 8...18)
        XCTAssertNil((10.0...20.0).without([5...25]))
    }

    // MARK: Captions

    func testOnlyTheMarkedPart() {
        let was = EditTests.doc().project.captionTracks[0]
        var c = was
        c.cues[0].text = "Opravený první řádek tady je"
        let fixed = c.cues[0]
        c.renew(heard(10, 15), in: [10...15], seed: UUID())
        clean(c)
        XCTAssertEqual(c.cues.first { $0.id == fixed.id }, fixed, "a correction outside stays to the letter")
        for q in was.cues where q.start < 9 && q.id != fixed.id || q.start > 15 { XCTAssertEqual(c.cues.first { $0.id == q.id }, q) }
        XCTAssertEqual(c.words.count, 30)
        XCTAssertEqual(c.words.filter { $0.text.hasPrefix("nove") }.map(\.text), (10..<15).map { "nove\($0)" })
    }

    /// The edges in the middle of lines: they keep the words outside, nothing is there twice.
    func testLinesOverTheEdges() {
        var c = EditTests.doc().project.captionTracks[0]
        c.renew(heard(11, 19), in: [12...18], seed: UUID())
        clean(c)
        let said = c.cues.map(\.text).joined(separator: " ").replacingOccurrences(of: "\n", with: " ").split(separator: " ").map(String.init)
        XCTAssertEqual(said, (0..<30).map { 12..<18 ~= $0 ? "nove\($0)" : "slovo\($0)" })
    }

    /// An edge in the middle of a word: it stays whole and once, also when it is heard a little elsewhere this time.
    func testEdgeInsideAWord() {
        for edge in stride(from: 12.0, through: 13.0, by: 0.05) {
            for shift in [-0.15, 0, 0.15] {
                var c = EditTests.doc().project.captionTracks[0]
                c.renew(heard(11, 20, shift: shift), in: [edge...18], seed: UUID())
                clean(c)
                let numbers = c.words.compactMap { Int($0.text.drop { !$0.isNumber }) }
                XCTAssertEqual(numbers, Array(0..<30), "edge \(edge), shift \(shift)")
            }
        }
    }

    /// In and Out are put by the picture, not by the sentences: lines are taken whole.
    func testWholeLines() {
        let c = EditTests.doc().project.captionTracks[0]   // lines 0.2-4.8, 5.2-9.8, 10.2-14.8…
        XCTAssertEqual(c.whole(6...14), 5.2...14.8, "most of both is inside")
        XCTAssertEqual(c.whole(8...21), 9.8...20.2, "most of both is outside")
        XCTAssertEqual(c.whole(5...10), 5...10, "between the lines")
        XCTAssertEqual(c.whole(6...7), 5.2...9.8, "inside one line")
        var n = c
        n.renew(heard(5, 16), in: [n.whole(6...14)], seed: UUID())
        clean(n)
        for q in c.cues where q.end < 5 || q.start > 15 { XCTAssertTrue(n.cues.contains(q), "the others to the letter") }
        XCTAssertEqual(n.words.count, 30)
    }

    func testFirstCaptionsOnlyForAPart() {
        var c = Captions(language: "cs", words: [], cues: [], style: CaptionStyle())
        let made = c.renew(heard(9, 16), in: [10...15], seed: UUID())
        clean(c)
        XCTAssertEqual(made, c.cues.map(\.id))
        XCTAssertEqual(c.words.map(\.text), (10..<15).map { "nove\($0)" })
    }

    /// Doing the same again gives the same ids (an edit runs again on what is on the disk).
    func testSameEveryTime() {
        let seed = UUID()
        var a = EditTests.doc().project.captionTracks[0], b = a
        a.renew(heard(11, 19), in: [12...18], seed: seed)
        b.renew(heard(11, 19), in: [12...18], seed: seed)
        XCTAssertEqual(a, b)
    }

    func testOneStepBack() throws {
        var d = EditTests.doc()
        let was = d.project, new = heard(12, 18), seed = UUID()
        try d.change("Titulky") { $0.captionTracks[0].renew(new, in: [12...18], seed: seed) }
        XCTAssertNotEqual(d.project.captionTracks, was.captionTracks)
        try d.undo()
        XCTAssertEqual(d.project.captionTracks, was.captionTracks)
    }

    // MARK: Picked things

    func testListeningToAPickedClip() {
        var p = EditTests.doc().project
        let c = p.clips.map(\.id)
        let one = p.hearing(only: [c[1]])
        XCTAssertEqual(one.clips.map { $0.volume > 0 }, [false, true, false])
        XCTAssertTrue(one.audio.isEmpty)
        // its voice was taken out onto a track of its own: the clip says what that track says
        p.clips[1].volume = 0
        p.audio.append(AudioItem(file: "b.mov", name: "hlas", sourceDuration: 40, start: 10, duration: 10))
        let voice = p.hearing(only: [c[1]])
        XCTAssertTrue(voice.audio.contains { $0.file == "b.mov" })
        XCTAssertTrue(voice.sounds(in: 10...20))
        // and a sound picked by itself
        let sound = p.hearing(only: [p.audio.last!.id])
        XCTAssertEqual(sound.audio.map(\.file), ["b.mov"])
        XCTAssertTrue(sound.clips.allSatisfy { $0.volume == 0 })
    }

    func testAClipOnAHigherTrack() throws {
        var p = EditTests.doc().project
        let id = p.clips[1].id
        p.carry([id], by: 0, up: 2)
        XCTAssertTrue(p.overlays.contains { $0.id == id })
        XCTAssertEqual(p.places(of: [id]), [10...20])
        let only = p.hearing(only: [id])
        XCTAssertTrue(only.sounds(in: 10...20))
        XCTAssertFalse(only.sounds(in: 0...10))
    }

    /// Everything stays at its time when only a piece is built for listening.
    func testAPieceOfALongProject() {
        var p = EditTests.doc().project
        p.clips[0].speed = 2
        let r = 12.0...14.0, near = p.near(r)
        XCTAssertLessThanOrEqual(near.clips.count, 3)
        for c in near.clips where !c.isGap {
            let k = near.clips.firstIndex { $0.id == c.id }!, w = p.clips.firstIndex { $0.id == c.id }!
            XCTAssertEqual(near.clipStarts[k], p.clipStarts[w], accuracy: 1e-6)
        }
        XCTAssertEqual(near.audio, p.audio)
    }

    // MARK: Edited while it listened

    func testWordsGoWithTheirFootage() {
        let was = EditTests.doc().project, id = was.clips[1].id
        var now = was
        now.clips.swapAt(0, 1)
        let (words, places) = was.follow(heard(10, 20), of: [id], to: now)
        XCTAssertEqual(words.first?.start ?? -1, 0.2, accuracy: 0.01)
        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places[0].lowerBound, 0, accuracy: 0.01)
        XCTAssertEqual(places[0].upperBound, 10, accuracy: 0.05)
        XCTAssertEqual(was.moved([12...14], to: now).first?.lowerBound ?? -1, 2, accuracy: 0.05)
    }

    /// At double speed the words are where they are heard.
    func testSpeed() {
        let was = EditTests.doc().project, id = was.clips[1].id
        var now = was
        now.clips[1].speed = 2
        let (words, places) = was.follow(heard(10, 20), of: [id], to: now)
        XCTAssertEqual(words.count, 10)
        XCTAssertEqual(words[4].start, 10 + 4.2 / 2, accuracy: 0.05)
        XCTAssertEqual(places.first?.upperBound ?? 0, 15, accuracy: 0.05)
    }
}
