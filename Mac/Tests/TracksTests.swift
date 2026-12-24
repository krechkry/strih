import XCTest
@testable import Bombocut

/// Every track of the timeline works the same: things go up, down and along it, nothing is lost and nothing else moves.
final class TracksTests: XCTestCase {
    /// Three clips of 10 s on V1, words over each, a title over the second one on V2, music.
    private func start() -> (ProjectDoc, [UUID]) {
        let d = EditTests.doc()
        return (d, d.project.clips.map(\.id))
    }
    private func go(_ d: inout ProjectDoc, _ body: @escaping (inout Project) throws -> Void) throws {
        try d.change("x", settled: true) { q in let was = q; try body(&q); q.captionTracks = q.captions(q.captionTracks, since: was) }
        let lane = d.project.overlayLanes
        XCTAssertTrue(d.project.overlays.allSatisfy { $0.lane == nil || $0.lane == lane[$0.id] }, "every layer knows its track")
        for (l, some) in d.project.picture.lanes { for (a, b) in zip(some, some.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + (b.cut == nil ? 0.01 : 2), "V\(l) has two things on one place") } }
    }
    /// "V1 a0+10 b10+10 | V2 title12+3"
    private func shape(_ p: Project) -> String {
        p.picture.lanes.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map { l, some in
            "V\(l) " + some.map { q in
                let n = q.clip(1).map { String($0.mediaFile.prefix(1)) } ?? { if case .layer(let o) = q { o.isText ? "T" : "i" } else { "?" } }()
                func f(_ v: Double) -> String { let r = (v * 100).rounded() / 100; return r == r.rounded() ? String(Int(r)) : String(r) }
                return "\(n)\(f(q.start))+\(f(q.length))"
            }.joined(separator: " ")
        }.joined(separator: " | ")
    }
    private func lines(_ p: Project) -> [Double] { p.captionTracks[0].cues.map { ($0.start * 10).rounded() / 10 } }

    func testUpAndDownAgain() throws {
        var (d, c) = start()
        let was = d.project
        XCTAssertEqual(shape(was), "V1 a0+10 b10+10 a20+10 | V2 T12+3")
        // onto the title: it is cut away under it, the clip's place on V1 is empty, its words stay with it
        try go(&d) { $0.carry([c[1]], by: 0, up: 2) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a20+10 | V2 T12+3 | V3 b10+10")
        XCTAssertEqual(d.project.duration, 30, accuracy: 0.001)
        XCTAssertEqual(lines(d.project), lines(was))
        XCTAssertEqual(d.project.audio, was.audio)
        try go(&d) { $0.carry([c[1]], by: 0, up: -2) }
        XCTAssertEqual(shape(d.project), shape(was))
        XCTAssertEqual(d.project.clips, was.clips, "the very same clips")
        XCTAssertEqual(lines(d.project), lines(was))
        // the title down on V1 cuts what is there and comes back up
        let t = was.overlays[0].id
        try go(&d) { $0.carry([t], by: 1, up: -1) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+3 T13+3 b16+4 a20+10")
        XCTAssertEqual(d.project.duration, 30, accuracy: 0.001)
        try go(&d) { $0.carry([t], by: -1, up: 1) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+3 b16+4 a20+10 | V2 T12+3")
    }

    func testAnyClipCanGoAnywhere() throws {
        var (d, c) = start()
        // the first one, and past the end of the video: it gets longer
        try go(&d) { $0.carry([c[0]], by: 25, up: 1) }
        XCTAssertEqual(shape(d.project), "V1 b10+10 a20+10 | V2 T12+3 a25+10")
        XCTAssertEqual(d.project.duration, 35, accuracy: 0.001)
        // all of them off V1
        try go(&d) { $0.carry([c[1], c[2]], by: 0, up: 2) }
        XCTAssertEqual(shape(d.project), "V2 T12+3 a25+10 | V3 b10+10 a20+10")
        XCTAssertEqual(d.project.duration, 35, accuracy: 0.001)
        // the emptied track in the middle stays, the empty one on top goes
        let t = d.project.overlays.first { $0.isText }!.id
        try go(&d) { $0.carry([t, c[0]], by: 0, up: -1) }
        XCTAssertEqual(shape(d.project), "V1 T12+3 a25+10 | V3 b10+10 a20+10")
        try go(&d) { $0.carry([c[1], c[2]], by: 0, up: -1) }
        XCTAssertEqual(shape(d.project), "V1 T12+3 a25+10 | V2 b10+10 a20+10")
        // never below V1 or before the start
        try go(&d) { $0.carry([c[1]], by: -50, up: -5) }
        XCTAssertEqual(shape(d.project), "V1 b0+10 T12+3 a25+10 | V2 a20+10")
        // through a file
        let read = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(d.project))
        XCTAssertEqual(shape(read), shape(d.project))
    }

    func testOverwritingOnAHigherTrack() throws {
        var (d, c) = start()
        try go(&d) { $0.carry([c[1], c[2]], by: 0, up: 2) }
        try go(&d) { $0.carry([c[2]], by: -4) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 | V2 T12+3 | V3 b10+6 a16+10")
        try go(&d) { $0.carry([c[2]], by: -4) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 | V2 T12+3 | V3 b10+2 a12+10")
        // a copy next to it, twice: two things of their own
        let (x, y) = (UUID(), UUID())
        try go(&d) { $0.carry([c[1]], by: 15, copy: x) }
        try go(&d) { $0.carry([c[1]], by: 18, up: -1, copy: y) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 | V2 T12+3 b28+2 | V3 b10+2 a12+10 b25+2")
        XCTAssertEqual(Set(d.project.picture.all.map(\.id)).count, 6)
        // in the middle of a long one: two pieces
        try go(&d) { $0.carry([c[1]], by: 6) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 | V2 T12+3 b28+2 | V3 a12+4 b16+2 a18+4 b25+2")
        XCTAssertEqual(d.project.footage.filter { $0.clip.mediaFile.hasPrefix("a") }.map(\.clip.inPoint).sorted().suffix(2).reduce(0) { $1 - $0 }, 6, accuracy: 0.001)
    }

    func testTrimsAndCutsAreTheSameOnEveryTrack() throws {
        for up in [0, 2] {
            var (d, c) = start()
            if up > 0 { try go(&d) { $0.carry(Set(c), by: 0, up: up) } }
            let v = "V\(1 + up) "
            func now() -> String { shape(d.project).components(separatedBy: " | ").first { $0.hasPrefix(v) }!.replacingOccurrences(of: v, with: "") }
            XCTAssertEqual(now(), "a0+10 b10+10 a20+10")
            try go(&d) { $0.pull(c[0], leading: false, toLength: 6, close: false) }
            XCTAssertEqual(now(), "a0+6 b10+10 a20+10")
            try go(&d) { $0.pull(c[0], leading: false, toLength: 13, close: false) }
            XCTAssertEqual(now(), "a0+13 b13+7 a20+10")
            _ = try d.undo(); _ = try d.undo()
            try go(&d) { $0.pull(c[0], leading: false, toLength: 6, close: true) }
            XCTAssertEqual(now(), "a0+6 b6+10 a16+10")
            try go(&d) { $0.pull(c[1], leading: true, toLength: 8, close: true) }
            XCTAssertEqual(now(), "a0+6 b6+8 a14+10")
            XCTAssertEqual(d.project.clipAnywhere(c[1])!.inPoint, 7, accuracy: 0.001)
            _ = try d.undo(); _ = try d.undo()
            try go(&d) { $0.moveCut(c[0], c[1], by: -2) }
            XCTAssertEqual(now(), "a0+8 b8+12 a20+10")
            try go(&d) { $0.moveCut(c[0], c[1], by: -9) }
            XCTAssertEqual(d.project.clipAnywhere(c[1])!.inPoint, 0, accuracy: 0.001, "only as far as there is footage")
            _ = try d.undo(); _ = try d.undo()
            try go(&d) { try $0.split([], at: 14) }
            XCTAssertEqual(now(), "a0+10 b10+4 b14+6 a20+10")
            try go(&d) { $0.takeOut([c[1]], close: false) }
            XCTAssertEqual(now(), "a0+10 b14+6 a20+10")
            _ = try d.undo()
            try go(&d) { $0.takeOut([c[1]], close: true) }
            XCTAssertEqual(now(), "a0+10 b10+6 a16+10")
            _ = try d.undo(); _ = try d.undo()
            // an empty place is picked and closes
            try go(&d) { $0.takeOut([c[1]], close: false) }
            let hole = up == 0 ? d.project.clips.first(where: \.isGap)!.id : d.project.holes.first { $0.lane == 3 }!.id
            try go(&d) { $0.takeOut([hole], close: false) }
            XCTAssertEqual(now(), "a0+10 a10+10")
            _ = try d.undo(); _ = try d.undo()
            // twice as fast: what comes after moves up
            try go(&d) { $0.editClips([c[0]]) { $0.speed = 2 } }
            if up > 0 { XCTAssertEqual(now(), "a0+5 b5+10 a15+10") }
        }
    }

    func testGapsClosedWhileMoving() throws {
        for up in [0, 2] {
            var (d, c) = start()
            if up > 0 { try go(&d) { $0.carry(Set(c), by: 0, up: up) } }
            let v = "V\(1 + up) "
            func now() -> String { shape(d.project).components(separatedBy: " | ").first { $0.hasPrefix(v) }!.replacingOccurrences(of: v, with: "") }
            try go(&d) { $0.pull(c[0], leading: false, toLength: 6, close: true) }
            try go(&d) { $0.tuck([c[2]], before: c[1], on: 1 + up, up: 0) }
            XCTAssertEqual(now(), "a0+6 a6+10 b16+10")
            try go(&d) { $0.tuck([c[0]], before: nil, on: 1 + up, up: 0) }
            XCTAssertEqual(now(), "a0+10 b10+10 a20+6")
        }
        // from one track between the things of another
        var (d, c) = start()
        try go(&d) { $0.tuck([c[1]], before: nil, on: 2, up: 1) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 | V2 T12+3 b15+10")
        try go(&d) { $0.tuck([c[1]], before: c[2], on: 1, up: -1) }
        XCTAssertEqual(shape(d.project).components(separatedBy: " | ")[0], "V1 a0+10 b10+10 a20+10")
    }

    func testNewFootageAndAStretchOut() throws {
        var (d, _) = start()
        var n = Clip(mediaFile: "n.mov", sourceDuration: 4); n.outPoint = 4
        XCTAssertEqual(d.project.freeLane(0...5), 2)
        XCTAssertEqual(d.project.freeLane(11...13), 3)
        try go(&d) { $0.bring([n], at: 8, lane: 2, insert: false) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 | V2 n8+4 T12+3")
        try go(&d) { $0.takeOut(9...13, close: false) }
        XCTAssertEqual(shape(d.project), "V1 a0+9 b13+7 a20+10 | V2 n8+1 T13+2")
        _ = try d.undo()
        try go(&d) { $0.takeOut(9...11, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+9 b9+9 a18+10 | V2 n8+1 n9+1 T10+3")
        _ = try d.undo()
        n.id = UUID()
        try go(&d) { [n] in $0.bring([n], at: 10, lane: 1, insert: true) }
        XCTAssertEqual(shape(d.project).components(separatedBy: " | ")[0], "V1 a0+10 n10+4 b14+10 a24+10")
        XCTAssertTrue(shape(d.project).hasSuffix("T16+3"), "the title goes with its picture")
    }

    func testSoundsHaveTracksToo() throws {
        var (d, _) = start()
        var s = AudioItem(file: "s.m4a", name: "s", sourceDuration: 5, start: 3, duration: 5)
        s.fadeIn = 1
        let m = d.project.audio[0].id, id = s.id
        try go(&d) { [s] in $0.audio.append(s) }
        XCTAssertEqual(d.project.soundLanes, [m: 1, id: 2])
        try go(&d) { $0.carrySounds([id], by: 4, down: 3) }
        XCTAssertEqual(d.project.soundLanes, [m: 1, id: 5])
        // onto the music: it is cut there like anywhere
        try go(&d) { $0.carrySounds([id], by: 0, down: -4) }
        XCTAssertEqual(d.project.audio.sorted { $0.start < $1.start }.map(\.start), [0, 7, 12])
        XCTAssertEqual(Set(d.project.soundLanes.values), [1])
        XCTAssertEqual(d.project.audio.first { $0.start == 12 }?.inPoint ?? 0, 12, accuracy: 0.001)
        let copy = UUID()
        try go(&d) { $0.carrySounds([id], by: 1, down: 1, copy: copy) }
        XCTAssertEqual(d.project.audio.count, 4)
        try go(&d) { $0.pullSound(id, leading: true, toLength: 3) }
        XCTAssertEqual(d.project.audio.first { $0.id == id }.map { [$0.start, $0.inPoint, $0.duration] }, [9, 2, 3])
    }

    func testHeadsOfTheTracks() throws {
        var (d, c) = start()
        try go(&d) { $0.carry([c[1]], by: 0, up: 2) }
        try go(&d) { $0.clips[0].disabled = true }
        let was = d.project
        try go(&d) { $0.flip(.hidden, "V1") }
        XCTAssertTrue(d.project.clips.allSatisfy(\.isOff))
        XCTAssertFalse(d.project.overlays.contains(where: \.isOff))
        try go(&d) { $0.flip(.silent, "V3") }
        XCTAssertEqual(d.project.clipAnywhere(c[1])?.volume, 0)
        // through a file, then as it was: the one switched off by hand stays off
        var read = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(d.project))
        read.flip(.hidden, "V1")
        read.flip(.silent, "V3")
        XCTAssertNil(read.tracks)
        XCTAssertEqual(read.clips.map(\.isOff), was.clips.map(\.isOff))
        XCTAssertEqual(read.clipAnywhere(c[1]), was.clipAnywhere(c[1]))
        // only one is heard
        try go(&d) { $0.flip(.silent, "V3"); $0.flip(.hidden, "V1"); $0.flip(.alone, "A1") }
        XCTAssertFalse(d.project.audio[0].isOff)
        XCTAssertTrue(d.project.footage.allSatisfy { $0.clip.volume == 0 })
        try go(&d) { $0.flip(.alone, "A1") }
        XCTAssertTrue(d.project.footage.allSatisfy { $0.clip.volume == 1 })
        // a locked one doesn't go with the footage
        try go(&d) { $0.flip(.locked, "V2") }
        XCTAssertEqual(d.project.locked, [d.project.overlays.first { $0.isText }!.id])
        try go(&d) { $0.pull(c[0], leading: false, toLength: 5, close: true) }
        XCTAssertEqual(d.project.overlays.first { $0.isText }!.start, 12, accuracy: 0.001)
    }

    /// The words go with the clip they are said in, to any track and back.
    func testCaptionsGoWithTheirClip() throws {
        var (d, c) = start()
        let was = lines(d.project), its = d.project.captionTracks[0].cues.filter { $0.start >= 10 && $0.start < 20 }.count
        XCTAssertGreaterThan(its, 0)
        try go(&d) { $0.carry([c[2]], by: 0, up: 3) }
        XCTAssertEqual(lines(d.project), was)
        try go(&d) { $0.carry([c[2]], by: 5) }
        XCTAssertEqual(lines(d.project), was.map { $0 >= 20 ? $0 + 5 : $0 })
        try go(&d) { $0.carry([c[2]], by: -5, up: -3) }
        XCTAssertEqual(lines(d.project), was)
        // over someone else who speaks: their words stay
        try go(&d) { $0.carry([c[1]], by: -10, up: 1) }
        XCTAssertEqual(lines(d.project).filter { $0 < 10 }, was.filter { $0 < 10 })
        XCTAssertEqual(d.project.captionTracks[0].cues.count, was.count - its)
    }

    /// A project from the iPhone shows its rows as tracks and an edit elsewhere leaves them alone.
    func testAProjectFromThePhone() throws {
        var (d, c) = start()
        var p = d.project
        var pic = Overlay(kind: .image(file: "x.png"), start: 1, duration: 4), vid = Overlay(kind: .video(file: "v.mov", sourceDuration: 9, inPoint: 2), start: 21, duration: 3)
        (pic.track, vid.track) = (1, 2)
        vid.blend = .screen
        p.overlays[0].track = 0
        p.overlays += [pic, vid]
        p.normalizeOverlays()
        XCTAssertEqual(shape(p), "V1 a0+10 b10+10 a20+10 | V2 i21+3 | V3 i1+4 | V4 T12+3")
        d = ProjectDoc(p)
        let was = d.project
        try go(&d) { $0.pull(c[2], leading: false, toLength: 8, close: false) }
        func plain(_ l: [Overlay]) -> [Overlay] { l.map { var o = $0; o.lane = nil; return o } }
        XCTAssertEqual(plain(d.project.overlays), plain(was.overlays))
        // what only a layer can do stays a layer on V1, over nothing
        try go(&d) { [vid] in $0.carry([vid.id], by: 0, up: -1) }
        XCTAssertEqual(d.project.overlayLanes[vid.id], 1)
        XCTAssertEqual(d.project.overlays.first { $0.id == vid.id }?.blend, .screen)
        XCTAssertEqual(shape(d.project).components(separatedBy: " | ")[0], "V1 a0+10 b10+10 a20+1 i21+3 a24+4")
    }

    func testTheSameEditMakesTheSameThings() throws {
        let (d, c) = start(), copy = UUID()
        var (a, b) = (d, d)
        for k in 0...1 {
            let one: (inout Project) throws -> Void = { p in
                p.carry([c[1]], by: -3, up: 1, copy: copy)
                try p.split([], at: 14)
                p.takeOut([c[0]], close: k > 5)
            }
            if k == 0 { try a.change("x", settled: true, one) } else { try b.change("x", settled: true, one) }
        }
        XCTAssertEqual(a.project.clips, b.project.clips)
        XCTAssertEqual(a.project.overlays, b.project.overlays)
    }

    func testPastedThingsGoBackToTheirTracks() throws {
        var (d, c) = start()
        let t = d.project.overlays[0].id, was = d.project
        let some = was.picture.lanes.flatMap { l, some in some.filter { [c[1], t].contains($0.id) }.map { (lane: l, piece: $0) } }
        let a = UUID(), b = UUID()
        // over what is there
        try go(&d) { $0.paste(some, at: 25, insert: false, copy: a) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+5 b25+10 | V2 T12+3 T27+3")
        XCTAssertEqual(d.project.clips.count + d.project.overlays.count, was.clips.count + was.overlays.count + 2)
        // with room made for it, in the middle of a clip
        try go(&d) { $0.paste(some, at: 5, insert: true, copy: b) }
        XCTAssertEqual(shape(d.project), "V1 a0+5 b5+10 a15+5 b20+10 a30+5 b35+10 | V2 T7+3 T22+3 T37+3")
    }

    func testBetweenTheOthersWithAnEmptyPlace() throws {
        var (d, c) = start()
        try go(&d) { $0.takeOut([c[1]], close: false) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a20+10 | V2 T12+3")
        // right after the first one, not at the end of the empty place
        let t = d.project.overlays[0].id
        try go(&d) { $0.tuck([t], after: c[0], before: nil, on: 1, up: -1) }
        XCTAssertEqual(shape(d.project).prefix(18), "V1 a0+10 T10+3 a23")
    }

    func testSpeedAndTransitionOnAnyTrack() throws {
        for up in [0, 1] {
            var (d, c) = start()
            try go(&d) { q in q.takeOut([q.overlays[0].id], close: false); q.captionTracks[0].cues = [] }
            if up == 1 { try go(&d) { $0.carry(Set(c), by: 0, up: 1) } }
            XCTAssertEqual(d.project.joints.map(\.id), [c[1], c[2]])
            XCTAssertEqual(d.project.joints.map(\.lane), [1 + up, 1 + up])
            XCTAssertEqual(d.project.joints.map(\.time), [10, 20])
            try go(&d) { try $0.setCut(c[1], CutTransition()) }
            XCTAssertNotNil(d.project.joints[0].cut, "V\(1 + up)")
            try go(&d) { try $0.setCut(c[1], nil) }
            try go(&d) { try $0.setSpeed([c[0]], 2) }
            XCTAssertEqual(shape(d.project), "V\(1 + up) a0+5 b5+10 a15+10")
            XCTAssertEqual(d.project.clip(seenAt: 7)?.clip.id, c[1])
        }
    }

    func testWhatIsSwitchedOffIsNotSeen() throws {
        var (d, c) = start()
        try go(&d) { $0.carry([c[2]], by: -20, up: 2) }
        XCTAssertEqual(d.project.clip(seenAt: 5)?.clip.id, c[2])
        try go(&d) { $0.editClips([c[2]]) { $0.disabled = true } }
        XCTAssertEqual(d.project.clip(seenAt: 5)?.clip.id, c[0], "the one under it is what one sees")
        XCTAssertEqual(d.project.clip(seenAt: 5, off: true)?.clip.id, c[2], "but it can be switched on again")
        XCTAssertNil(d.project.clip(seenAt: 25), "an empty place")
    }

    func testEverythingSelectedGoesTogether() throws {
        var (d, c) = start()
        let p = d.project, line = p.captionTracks[0].cues[1].id, sound = p.audio[0].id, from = p.audio[0].start
        try go(&d) { $0.carry(all: [c[1], line, sound], by: 40, up: 1) }
        XCTAssertEqual(d.project.clipAnywhere(c[1]).map { _ in d.project.footage.first { $0.clip.id == c[1] }!.start }!, 50, accuracy: 0.001)
        XCTAssertEqual(d.project.audio[0].start, from + 40, accuracy: 0.001)
        XCTAssertEqual(d.project.captionTracks[0].cues.first { $0.id == line }!.start, p.captionTracks[0].cues[1].start + 40, accuracy: 0.001)
        // back past the start: all by the same, the first of them stops at 0
        try go(&d) { $0.carry(all: [c[1], sound], by: -100) }
        XCTAssertEqual(d.project.audio[0].start, 0, accuracy: 0.001)
        XCTAssertEqual(d.project.footage.first { $0.clip.id == c[1] }!.start, 10 - from, accuracy: 0.001)
    }
}
