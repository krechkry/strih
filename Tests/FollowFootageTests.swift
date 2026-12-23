import XCTest
@testable import Bombocut

/// Captions, layers and sounds follow the footage they belong to when clips are cut, moved or change their speed.
final class FollowFootageTests: XCTestCase {
    /// Two files, three clips of 10 s, ten words a clip (one a second, 0.6 s long), five words on a line.
    private func project() -> Project {
        var p = Project(name: "t")
        func clip(_ m: String, _ a: Double, _ b: Double) -> Clip { var c = Clip(mediaFile: m, sourceDuration: 40); c.inPoint = a; c.outPoint = b; return c }
        p.clips = [clip("a.mov", 0, 10), clip("b.mov", 5, 15), clip("a.mov", 20, 30)]
        let words = (0..<30).map { CaptionWord(text: "slovo\($0)", start: Double($0) + 0.2, end: Double($0) + 0.8) }
        let cues = stride(from: 0, to: 30, by: 5).map { k -> CaptionCue in
            let w = Array(words[k..<k + 5])
            return CaptionCue(start: w[0].start, end: w[4].end, text: w.map(\.text).joined(separator: " "), words: w)
        }
        p.captionTracks = [Captions(language: "cs", words: words, cues: cues, style: CaptionStyle())]
        return p
    }

    /// This stretch of the first clip's footage goes out and the gap closes.
    private func cut(_ p: Project, _ from: Double, _ to: Double) -> Project {
        var n = p
        let c = p.clips[0]
        var a = c, b = c
        a.outPoint = from
        b.inPoint = to
        if from > c.inPoint { b.id = UUID() }
        n.clips.replaceSubrange(0...0, with: from > c.inPoint ? [a, b] : [b])
        n.follow(from: p)
        return n
    }

    func testLineStartsWithTheFirstWordThatStayed() {
        let q = cut(project(), 0, 1.9).captionTracks[0].cues
        XCTAssertEqual(q.count, 6)
        XCTAssertEqual(q[0].text, "slovo2 slovo3 slovo4")
        XCTAssertEqual(q[0].start, 0.3, accuracy: 0.01)
        XCTAssertEqual(q[0].end, 2.9, accuracy: 0.01)
        XCTAssertEqual(q[1].start, 3.3, accuracy: 0.01)
    }

    func testLineLastsOverACutInsideIt() {
        let q = cut(project(), 2, 3).captionTracks[0].cues
        XCTAssertEqual(q.count, 6)
        XCTAssertEqual(q[0].text, "slovo0 slovo1 slovo3 slovo4")
        XCTAssertEqual(q[0].end, 3.8, accuracy: 0.01)
        near(q[0].words.map(\.start), [0.2, 1.2, 2.2, 3.2])
    }

    func testLineIsGoneOnlyWithAllItsWords() {
        let q = cut(project(), 0, 5.1).captionTracks[0].cues
        XCTAssertEqual(q.count, 5)
        XCTAssertEqual(q[0].text, "slovo5 slovo6 slovo7 slovo8 slovo9")
    }

    /// Several pauses taken out of one line (Remove silence): it goes on to its last word and keeps its tail.
    func testLineLastsOverMoreCuts() {
        var p = project()
        p.captionTracks[0].cues[0].end = 4.95
        var n = p
        let c = p.clips[0]
        n.clips.replaceSubrange(0...0, with: [(0.0, 0.9), (1.1, 1.9), (2.1, 2.9), (3.1, 10.0)].enumerated().map { k, r in
            var x = c
            if k > 0 { x.id = UUID() }
            (x.inPoint, x.outPoint) = r
            return x
        })
        n.follow(from: p)
        let q = n.captionTracks[0].cues[0]
        XCTAssertEqual(q.text, p.captionTracks[0].cues[0].text)
        XCTAssertEqual(q.end, 4.35, accuracy: 0.01)
    }

    /// A line over two clips keeps its length when something else on the timeline changes.
    func testLineOverTwoClipsStaysWhole() {
        var p = project()
        p.captionTracks[0].cues[1].end = 11.5
        p.captionTracks[0].cues[1].words.append(CaptionWord(text: "konec", start: 10.9, end: 11.4))
        p.captionTracks[0].cues.remove(at: 2)
        var n = p
        n.clips[2].outPoint = 29
        n.follow(from: p)
        XCTAssertEqual(n.captionTracks[0].cues[1].end, 11.5, accuracy: 0.01)
    }

    /// The other half of a line moved elsewhere: the line stays where its first half is, it doesn't stretch there.
    @MainActor func testLineDoesNotReachOverOtherClips() {
        let p = project()
        var n = p
        let (a, b) = EditorModel.clipHalves(p.clips[0], at: 2)!
        n.clips = [a, p.clips[1], p.clips[2], b]
        n.follow(from: p)
        let q = n.captionTracks[0].cues.first { $0.id == p.captionTracks[0].cues[0].id }!
        XCTAssertEqual(q.end, 2, accuracy: 0.03)
    }

    /// The text of a line that was rewritten stays as it was written, line breaks of the others stay too.
    func testTextOfTheLine() {
        var p = project()
        p.captionTracks[0].cues[0].text = "Slovo0 slovo1,\nslovo2 slovo3 slovo4"
        XCTAssertEqual(cut(p, 2, 3).captionTracks[0].cues[0].text, "Slovo0 slovo1,\nslovo3 slovo4")
        XCTAssertEqual(cut(p, 1, 2).captionTracks[0].cues[0].text, "Slovo0\nslovo2 slovo3 slovo4")
        p.captionTracks[0].cues[0].text = "Úplně jiný text"
        XCTAssertEqual(cut(p, 2, 3).captionTracks[0].cues[0].text, "Úplně jiný text")
    }

    /// A text and a sound whose very start was cut out start with the first moment under them that stayed.
    func testLayerAndSoundStartWithWhatStayed() {
        var p = project()
        p.overlays = [Overlay(kind: .text("a"), start: 1, duration: 4), Overlay(kind: .text("b"), start: 6, duration: 2)]
        p.audio = [AudioItem(file: "m.m4a", name: "m", sourceDuration: 60, start: 1, duration: 4)]
        let n = cut(p, 0, 3)
        near(n.overlays.map(\.start), [0, 3])
        XCTAssertEqual(n.audio[0].start, 0, accuracy: 0.01)
        // cut in the middle of the clip: from its end on
        let m = cut(p, 0.5, 3)
        XCTAssertEqual(m.overlays[0].start, 0.5, accuracy: 0.01)
        XCTAssertEqual(m.audio[0].start, 0.5, accuracy: 0.01)
    }

    /// Nothing under a layer stayed: it stays where it was, like before.
    func testLayerWithNoFootageLeftStays() {
        var p = project()
        p.overlays = [Overlay(kind: .text("a"), start: 1, duration: 1)]
        XCTAssertEqual(cut(p, 0, 3).overlays[0].start, 1, accuracy: 0.001)
    }

    /// A clip dropped into a fast Stack plays fast right away: what comes after it follows by its real length.
    @MainActor func testClipPutIntoAFastStack() {
        var p = project()
        p.clips.insert(Clip(mediaFile: "c.mov", sourceDuration: 10), at: 1)
        var st = ClipStack(clipIDs: [p.clips[0].id, p.clips[1].id])
        st.speed = 2
        p.stacks = [st]
        p.syncStackSpeeds()                                                  // 0...5, 5...10, 10...20, 20...30
        p.captionTracks[0].cues = [CaptionCue(start: 12, end: 14, text: "x", words: [CaptionWord(text: "x", start: 12, end: 13)])]
        p.captionTracks[0].words = p.captionTracks[0].cues[0].words
        p.overlays = [Overlay(kind: .text("a"), start: 12, duration: 2)]
        p.audio = [AudioItem(file: "m.m4a", name: "m", sourceDuration: 60, start: 12, duration: 4)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.mutate { $0.clips.insert(Clip(mediaFile: "d.mov", sourceDuration: 4), at: 1) }
        XCTAssertEqual(model.project.stacks[0].clipIDs.count, 3)
        XCTAssertEqual(model.project.duration, 32, accuracy: 0.001)          // 4 s at 2x
        near([model.project.captionTracks[0].cues[0].start, model.project.overlays[0].start, model.project.audio[0].start], [14, 14, 14])
        // out of the Stack again: it plays 4 s, everything after it moves with it
        let id = model.project.clips[1].id
        model.mutate { q in
            q.clips.append(q.clips.remove(at: 1))
            q.leaveStackIfMovedAway(id)
        }
        near([model.project.captionTracks[0].cues[0].start, model.project.overlays[0].start, model.project.audio[0].start], [12, 12, 12])
    }

    /// Reverse on a clip with a trimmed start, and back again: what is over it stays where it was.
    @MainActor func testReverseMovesNothing() {
        var p = project()
        let even = p
        p.clips[1].speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.5, v: 3), SpeedPoint(t: 1, v: 1)]
        p.follow(from: even)
        p.overlays = [Overlay(kind: .text("a"), start: 11, duration: 2), Overlay(kind: .text("b"), start: 2, duration: 1)]
        p.audio = [AudioItem(file: "m.m4a", name: "m", sourceDuration: 60, start: 12, duration: 4)]
        let id = p.clips[1].id
        func times(_ q: Project) -> [Double] {
            q.captionTracks[0].cues.flatMap { [$0.start, $0.end] } + q.captionTracks[0].words.map(\.start) + q.overlays.map(\.start) + q.audio.map(\.start)
        }
        var r = p
        r.clips[1] = p.clips[1].reversing(to: "r.mov", length: 10)
        r.follow(from: p, held: [id])
        XCTAssertEqual(r.captionTracks[0].cues.count, 6)
        near(times(r), times(p))
        let model = EditorModel(project: r, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = id
        model.reverseSelected()
        XCTAssertNil(model.project.clips[1].reversed)
        XCTAssertEqual(model.project.clips[1].inPoint, 5, accuracy: 0.001)
        near(times(model.project), times(p))
    }

    private func near(_ a: [Double], _ b: [Double], line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 0.01, line: line) }
    }
}
