import XCTest
@testable import Bombocut

/// What the hand does to the timeline: trims, moves, gaps. Nothing else may move, everything comes back in one step.
final class CutsTests: XCTestCase {
    /// Three clips of 10 s (each from the middle of its footage), a line of captions a clip, a layer, music.
    private func start() -> (ProjectDoc, [UUID]) {
        let d = EditTests.doc()
        return (d, d.project.clips.map(\.id))
    }
    private func shape(_ p: Project) -> [String] {
        p.starts.map { "\($0.clip.isGap ? "gap" : $0.clip.mediaFile.prefix(1).description)\(String(format: "%.2f+%.2f", $0.start, $0.clip.duration))" }
    }

    func testRemovingWithAndWithoutClosing() throws {
        var (d, c) = start()
        try d.change("x") { $0.remove([c[1]], close: true) }
        XCTAssertEqual(shape(d.project), ["a0.00+10.00", "a10.00+10.00"])
        XCTAssertEqual(d.project.captionTracks[0].cues.count, 4, "its lines went with it")
        XCTAssertTrue(d.project.overlays.isEmpty || d.project.overlays[0].start >= 9.9)
        XCTAssertEqual(d.project.audio[0].duration, 30, accuracy: 1e-9)
        _ = try d.undo()

        try d.change("x", still: true) { $0.remove([c[1]], close: false) }
        XCTAssertEqual(shape(d.project), ["a0.00+10.00", "gap10.00+10.00", "a20.00+10.00"])
        XCTAssertEqual(d.project.overlays[0].start, 12, accuracy: 1e-9, "nothing else moves")
        XCTAssertEqual(d.project.captionTracks[0].cues.last!.words.last!.end, 29.8, accuracy: 0.01)
        XCTAssertFalse(d.project.captionTracks[0].cues.contains { $0.start > 10 && $0.start < 19.9 }, "nobody speaks in an empty place")
        // the empty place itself always closes
        let gap = d.project.clips[1].id
        try d.change("x") { $0.remove([gap], close: false) }
        XCTAssertEqual(shape(d.project), ["a0.00+10.00", "a10.00+10.00"])
    }

    /// A transcript made in the window is there for a model too.
    func testWordsMadeInTheWindowCanBeReadByAModel() throws {
        var p = start().0.project
        let caps = p.captionTracks
        p.captionTracks = []
        var d = ProjectDoc(p)
        XCTAssertTrue(d.spoken.allSatisfy(\.words.isEmpty))
        try d.change("x") { $0.captionTracks = caps }
        XCTAssertFalse(d.spoken.allSatisfy(\.words.isEmpty))
        XCTAssertEqual(d.spoken.map(\.words.count), ProjectDoc(d.project).spoken.map(\.words.count))
    }

    /// A mark in the text holds on to the footage: cutting before it, inside it and all of it.
    func testAMarkStaysOnItsWords() throws {
        var (d, c) = start()
        let at = Heard.under(12...18, d.project)
        XCTAssertEqual(at.count, 1)
        func now() -> [Double]? { Heard.place(at, d.project).map { [$0.lowerBound, $0.upperBound].map { ($0 * 100).rounded() / 100 } } }
        XCTAssertEqual(now(), [12, 18])
        try d.change("x") { $0.trim(c[0], leading: false, toLength: 6, close: true) }
        XCTAssertEqual(now(), [8, 14])
        try d.change("x") { $0.trim(c[1], leading: false, toLength: 5, close: true) }
        XCTAssertEqual(now(), [8, 11], "the rest of it is cut out")
        try d.change("x") { $0.remove([c[1]], close: true) }
        XCTAssertNil(now())
        for _ in 0..<3 { _ = try d.undo() }
        XCTAssertEqual(now(), [12, 18])
        // over the edge of two clips
        let two = Heard.under(8...13, d.project)
        XCTAssertEqual(two.count, 2)
        XCTAssertEqual(try XCTUnwrap(Heard.place(two, d.project)).lowerBound, 8, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(Heard.place(two, d.project)).upperBound, 13, accuracy: 0.01)
    }

    /// A file of suggestions that can't be read stays on the disk, the others are taken.
    @MainActor
    func testSuggestionsThatCantBeReadAreKept() throws {
        let store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString)), id = UUID()
        try ClipIdea.save([ClipIdea(at: Heard(media: "a.mov", from: 1, to: 2), name: "x", why: nil, who: "tester")], id, store)
        try Data("{".utf8).write(to: ClipIdea.folder(id, store).appendingPathComponent("0.json"))
        XCTAssertEqual(ClipIdea.take(id, store).map(\.name), ["x"])
        XCTAssertTrue(ClipIdea.waiting(id, store).isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ClipIdea.folder(id, store).path), ["0.json.unread"])
    }

    func testTrimLeavesOrCloses() throws {
        var (d, c) = start()
        try d.change("x") { $0.trim(c[0], leading: false, toLength: 6, close: true) }
        XCTAssertEqual(shape(d.project), ["a0.00+6.00", "b6.00+10.00", "a16.00+10.00"])
        XCTAssertEqual(d.project.overlays[0].start, 8, accuracy: 0.01, "a title stays with its picture")
        _ = try d.undo()
        try d.change("x", still: true) { $0.trim(c[0], leading: false, toLength: 6, close: false) }
        XCTAssertEqual(shape(d.project), ["a0.00+6.00", "gap6.00+4.00", "b10.00+10.00", "a20.00+10.00"])
        // longer goes over the neighbour
        try d.change("x", still: true) { $0.trim(c[0], leading: false, toLength: 13, close: false) }
        XCTAssertEqual(shape(d.project), ["a0.00+13.00", "b13.00+7.00", "a20.00+10.00"])
        XCTAssertEqual(d.project.clips[1].inPoint, 8, accuracy: 0.001, "its frames stay where they were")
        // never past the footage: b.mov is used from 5 s on
        try d.change("x", still: true) { $0.trim(c[1], leading: true, toLength: 50, close: false) }
        XCTAssertEqual(d.project.clips[1].inPoint, 0, accuracy: 0.001)
        XCTAssertEqual(d.project.duration, 30, accuracy: 0.001)
    }

    func testRollKeepsTheLength() throws {
        var (d, c) = start()
        try d.change("x") { $0.roll(c[0], c[1], by: -2) }
        XCTAssertEqual(shape(d.project), ["a0.00+8.00", "b8.00+12.00", "a20.00+10.00"])
        try d.change("x") { $0.roll(c[0], c[1], by: -9) }
        XCTAssertEqual(d.project.clips[1].inPoint, 0, accuracy: 0.001, "only as far as there is footage")
        XCTAssertEqual(d.project.duration, 30, accuracy: 0.001)
    }

    func testMovingAndPuttingIn() throws {
        var (d, c) = start()
        try d.change("x") { $0.reorder([c[2]], to: 2) }
        XCTAssertEqual(d.project.clips.map(\.id), [c[2], c[0], c[1]])
        _ = try d.undo()
        XCTAssertEqual(d.project.clips.map(\.id), c)
        // over the rest: what is under it is cut away, its old place stays empty
        try d.change("x", still: true) { $0.moveOver([c[2]], by: -5) }
        XCTAssertEqual(shape(d.project), ["a0.00+10.00", "b10.00+5.00", "a15.00+10.00", "gap25.00+5.00"], "the music plays on to the end")
        _ = try d.undo()
        var n = Clip(mediaFile: "n.mov", sourceDuration: 4); n.outPoint = 4
        try d.change("x") { $0.insert([n], at: 5) }
        XCTAssertEqual(shape(d.project), ["a0.00+5.00", "n5.00+4.00", "a9.00+5.00", "b14.00+10.00", "a24.00+10.00"])
        _ = try d.undo()
        try d.change("x", still: true) { $0.overwrite([n], at: 8) }
        XCTAssertEqual(shape(d.project), ["a0.00+8.00", "n8.00+4.00", "b12.00+8.00", "a20.00+10.00"])
    }

    func testTheSameEditMakesTheSameIds() throws {
        let (d, c) = start()
        var (a, b) = (d, d)
        for k in 0...1 {
            let go: (inout Project) throws -> Void = { p in try p.split([c[1]], at: 14); p.remove([c[0]], close: false) }
            if k == 0 { try a.change("x", still: true, go) } else { try b.change("x", still: true, go) }
        }
        XCTAssertEqual(a.project.clips, b.project.clips)
        XCTAssertEqual(a.project.overlays, b.project.overlays)
    }

    func testSplittingLayersAndSounds() throws {
        var (d, _) = start()
        let o = d.project.overlays[0].id, s = d.project.audio[0].id
        try d.change("x") { try $0.split([o, s], at: 13) }
        XCTAssertEqual(d.project.overlays.map(\.duration), [1, 2])
        XCTAssertEqual(d.project.audio.map(\.start), [0, 13])
        XCTAssertEqual(d.project.audio[1].inPoint, 13, accuracy: 1e-9)
        XCTAssertEqual(d.project.clips.count, 3)
        XCTAssertThrowsError(try d.change("x") { try $0.split([o], at: 20) })
    }

    func testMusicStaysWhereItIsPut() throws {
        var (d, c) = start()
        let s = d.project.audio[0].id
        try d.change("x") { p in p.audio[0].start = 4 }
        XCTAssertEqual(d.project.audio.first { $0.id == s }?.start, 4)
        try d.change("x") { $0.remove([c[0]], close: true) }
        XCTAssertEqual(d.project.audio.first { $0.id == s }?.start, 4)
    }

    func testStretchesOutAndOnlyAPartLeft() throws {
        var (d, _) = start()
        try d.change("x") { $0.cutOut([2...4, 9...12]) }
        XCTAssertEqual(shape(d.project), ["a0.00+2.00", "a2.00+5.00", "b7.00+8.00", "a15.00+10.00"])
        XCTAssertEqual(d.project.clips[1].inPoint, 4, accuracy: 0.001)
        XCTAssertEqual(d.project.clips[2].inPoint, 7, accuracy: 0.001)
        XCTAssertFalse(d.project.captionTracks[0].cues.contains { $0.text.contains("slovo2 ") || $0.text.contains("slovo10") }, "what is cut isn't said")
        _ = try d.undo()
        try d.change("x") { $0.leave(only: 8...14) }
        XCTAssertEqual(shape(d.project), ["a0.00+2.00", "b2.00+4.00"])
        XCTAssertEqual(d.project.clips[0].inPoint, 8, accuracy: 0.001)
        XCTAssertNil(d.project.clips[0].cut)
    }

    /// A song that ended with the video ends with it again, one that ended elsewhere stays as it was put.
    func testMusicEndsWithTheVideo() throws {
        let (d, c) = start()
        var p = d.project
        p.remove([c[1]], close: true)
        p.musicToEnd(from: d.project)
        XCTAssertEqual(p.audio[0].end, 20, accuracy: 0.001)
        let short = p
        p.clips.append(Clip(mediaFile: "long.mov", sourceDuration: 90))
        p.musicToEnd(from: short)
        XCTAssertEqual(p.audio[0].duration, 60, accuracy: 0.001, "no longer than the song is")
        var q = d.project
        q.audio[0].duration = 12
        let was = q
        q.remove([c[1]], close: true)
        q.musicToEnd(from: was)
        XCTAssertEqual(q.audio[0].duration, 12, accuracy: 0.001)
    }

    /// Footage in the window's list that isn't in the video: a model knows it and can put it there.
    func testFootageThatIsntInTheVideo() throws {
        var (d, _) = start()
        let street = Listed(media: "c.mov", title: "Ulice", length: 9), song = Listed(media: "n.m4a", title: "Píseň", length: 60, sound: true)
        d.know([Listed(media: "a.mov", title: "Kopec", length: 40), street, song])
        d.know([street, song])
        XCTAssertEqual(d.spoken.map(\.name), ["A1", "A2", "A3", "M1"])
        XCTAssertEqual(d.unused.map(\.media), ["c.mov", "n.m4a"])
        XCTAssertEqual(d.unused[0].title, "Ulice")
        // taken out of the list: it isn't offered any more
        d.know([street])
        XCTAssertEqual(d.unused.map(\.media), ["c.mov"])
    }

    /// A held picture goes between the halves of its clip, everything after it waits two seconds longer.
    func testHoldingAPicture() throws {
        var (d, c) = start()
        let one = d.project.clips[1], src = one.retime.source(atLocal: 4), last = d.project.captionTracks[0].cues.last!.start
        var still = StillVideo.clip(URL(fileURLWithPath: "/still.mov"), size: CGSize(width: 1920, height: 1080), duration: 2)
        try d.change("x") { try $0.hold(still, in: c[1], at: src) }
        XCTAssertEqual(shape(d.project), ["a0.00+10.00", "b10.00+4.00", "s14.00+2.00", "b16.00+6.00", "a22.00+10.00"])
        XCTAssertEqual(d.project.captionTracks[0].cues.last!.start, last + 2, accuracy: 0.02)
        XCTAssertEqual(Set(d.project.clips.map(\.id)).count, 5)
        // at the very start of a clip nothing is cut
        still.id = UUID()
        try d.change("x") { try $0.hold(still, in: c[0], at: $0.clips[0].inPoint) }
        XCTAssertEqual(shape(d.project).prefix(2), ["s0.00+2.00", "a2.00+10.00"])
        _ = try d.undo(); _ = try d.undo()
        XCTAssertEqual(shape(d.project).count, 3)
    }

    /// A clip turned backwards keeps what lies over it, and comes back the same.
    func testBackwardsKeepsWhatLiesOverIt() throws {
        var (d, c) = start()
        let was = d.project
        try d.change("x") { q in let k = q.index(c[1])!; q.clips[k] = q.clips[k].reversing(to: "turned.mov", length: 10) }
        XCTAssertEqual(shape(d.project)[1], "t10.00+10.00")
        XCTAssertEqual(d.project.captionTracks[0].cues.map(\.start), was.captionTracks[0].cues.map(\.start))
        XCTAssertEqual(d.project.overlays.map(\.start), was.overlays.map(\.start))
        try d.change("x") { q in let k = q.index(c[1])!; q.clips[k] = q.clips[k].unreversed() }
        XCTAssertEqual(d.project.clips[1].inPoint, was.clips[1].inPoint, accuracy: 1e-6)
        XCTAssertEqual(d.project.clips[1].mediaFile, was.clips[1].mediaFile)
        XCTAssertEqual(d.project.captionTracks[0].cues.map(\.start), was.captionTracks[0].cues.map(\.start))
    }
}
