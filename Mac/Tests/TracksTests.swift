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
        try d.change("x", settled: true) { q in let was = q; try body(&q); q.captionTracks = q.captions(q.captionTracks, since: was); q.hear(since: was) }
        let lane = d.project.overlayLanes
        XCTAssertTrue(d.project.overlays.allSatisfy { $0.lane == nil || $0.lane == lane[$0.id] }, "every layer knows its track: " + shape(d.project) + " \(d.project.overlays.map { [$0.track ?? -1, $0.lane ?? -1, lane[$0.id] ?? -1] })")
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
        XCTAssertEqual(d.project.locked.subtracting(d.project.gaps), [d.project.overlays.first { $0.isText }!.id])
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
        (vid.blend, vid.behindSubject) = (.screen, true)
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

    /// How a clip mixes with what is under it goes with it: up, down, cut in two, copied, taken back, saved.
    func testTheModeGoesWithTheClip() throws {
        var (d, c) = start()
        try go(&d) { $0.eachLook([c[1]]) { $0.blend = .screen; $0.opacity = 0.4 } }
        let was = d.project
        XCTAssertEqual(was.clips[1].blend, .screen)
        try go(&d) { $0.carry([c[1]], by: 0, up: 2) }
        let up = try XCTUnwrap(d.project.overlays.first { $0.id == c[1] })
        XCTAssertEqual(up.blend, .screen, "apps that only know layers see it too")
        XCTAssertNil(up.clip?.clip.blend, "it is kept in one place")
        XCTAssertEqual(d.project.looks([c[1]])[0].blend, .screen)
        // changed up there
        try go(&d) { $0.eachLook([c[1]]) { $0.blend = .darken } }
        XCTAssertEqual(d.project.overlays.first { $0.id == c[1] }?.blend, .darken)
        try go(&d) { $0.carry([c[1]], by: 0, up: -2) }
        XCTAssertEqual(d.project.clips[1].blend, .darken)
        XCTAssertEqual(d.project.clips[1].opacity, 0.4)
        for _ in 0..<3 { try d.undo() }
        XCTAssertEqual(d.project.clips, was.clips)
        try go(&d) { try $0.split([c[1]], at: 14) }
        XCTAssertEqual(d.project.clips.map(\.blend), [nil, .screen, .screen, nil])
        let again = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(d.project))
        XCTAssertEqual(again.clips, d.project.clips)
        // a video that an iPhone put over the picture mixes the same on the first track
        var vid = Overlay(kind: .video(file: "v.mov", sourceDuration: 9, inPoint: 2), start: 1, duration: 3)
        vid.blend = .multiply
        var p = was
        p.overlays.append(vid)
        p.normalizeOverlays()
        d = ProjectDoc(p)
        try go(&d) { [vid] q in q.carry([vid.id], by: 0, up: 1 - q.overlayLanes[vid.id]!) }
        XCTAssertEqual(d.project.clips.first { $0.id == vid.id }?.blend, .multiply)
    }

    /// Nothing of the mode is written into projects that don't use it, and an app that doesn't know it keeps it.
    func testTheModeInTheFile() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        func text(_ c: Clip) throws -> String { String(decoding: try ProjectCoder.encode(c), as: UTF8.self) }
        XCTAssertFalse(try text(c).contains("blend"))
        c.blend = .softLight
        XCTAssertTrue(try text(c).contains("softLight"))
        XCTAssertEqual(try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(c)), c)
        // a mode from a newer app: the clip is there, mixed as usual
        let odd = Data(try text(c).replacingOccurrences(of: "softLight", with: "vividLight").utf8)
        XCTAssertNil(try ProjectCoder.decode(Clip.self, from: odd).blend)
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
            // faster: an empty place, or everything moves up
            try go(&d) { try $0.setSpeed([c[0]], 2) }
            XCTAssertEqual(shape(d.project), "V\(1 + up) a0+5 b10+10 a20+10")
            // slower again: into the empty place first, then the rest makes room
            try go(&d) { try $0.setSpeed([c[0]], 1.25) }
            XCTAssertEqual(shape(d.project), "V\(1 + up) a0+8 b10+10 a20+10")
            try go(&d) { try $0.setSpeed([c[0]], 0.5) }
            XCTAssertEqual(shape(d.project), "V\(1 + up) a0+20 b20+10 a30+10")
            try go(&d) { try $0.setSpeed([c[0]], 2, close: true) }
            XCTAssertEqual(shape(d.project), "V\(1 + up) a0+5 b5+10 a15+10")
            XCTAssertEqual(d.project.clip(seenAt: 7)?.clip.id, c[1])
        }
    }

    /// V1 a b a, a title over each, music under all of it, the voice of the last clip on its own.
    private func crowd() throws -> (ProjectDoc, [UUID], titles: [UUID], voice: UUID) {
        var (d, c) = start()
        let t = [2.0, 12, 24].map { Overlay(kind: .text("T"), start: $0, duration: 3) }
        var v = AudioItem(file: "a.mov", name: "voice", sourceDuration: 40, start: 20, duration: 10)
        v.lane = 2
        let voice = v
        try go(&d) { q in q.overlays = []; q.lay({ var p = q.picture; p.lanes[2] = t.map { .layer($0) }; return p }()); q.audio.append(voice) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 | V2 T2+3 T12+3 T24+3")
        return (d, c, t.map(\.id), voice.id)
    }
    private func at(_ d: ProjectDoc, _ id: UUID) -> Double { d.project.overlays.first { $0.id == id }?.start ?? d.project.audio.first { $0.id == id }?.start ?? -1 }

    func testEverythingAfterAPlaceGoesTogether() throws {
        // slower: the titles, the voice and the lines go exactly as far as the picture
        var (d, c, t, voice) = try crowd()
        let was = d.project
        try go(&d) { try $0.setSpeed([c[0]], 0.5) }
        XCTAssertEqual(shape(d.project), "V1 a0+20 b20+10 a30+10 | V2 T2+3 T22+3 T34+3")
        XCTAssertEqual(at(d, voice), 30, accuracy: 0.001)
        XCTAssertEqual(d.project.audio[0].start, 0)
        XCTAssertEqual(d.project.captionTracks[0].cues.count, 6)
        XCTAssertEqual(d.project.captionTracks[0].cues.last!.start, was.captionTracks[0].cues.last!.start + 10, accuracy: 0.01)
        _ = try d.undo()
        // out with the middle one: what lay over it stays seen and out of the way
        try go(&d) { $0.takeOut([c[1]], close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 | V2 T2+3 T14+3 | V3 T12+3")
        XCTAssertEqual(at(d, voice), 10, accuracy: 0.001)
        XCTAssertEqual(at(d, t[2]), 14, accuracy: 0.001)
        _ = try d.undo()
        // with its title
        try go(&d) { $0.takeOut([c[1], t[1]], close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 | V2 T2+3 T14+3")
        _ = try d.undo()
        // an edge with gaps closed: the end, then the start
        try go(&d) { $0.pull(c[0], leading: false, toLength: 7, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+7 b7+10 a17+10 | V2 T2+3 T9+3 T21+3")
        XCTAssertEqual(at(d, voice), 17, accuracy: 0.001)
        _ = try d.undo()
        try go(&d) { $0.pull(c[1], leading: true, toLength: 9, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+9 a19+10 | V2 T2+3 T11+3 T23+3")
        _ = try d.undo()
        try go(&d) { $0.pull(c[1], leading: true, toLength: 12, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+12 a22+10 | V2 T2+3 T14+3 T26+3")
        XCTAssertEqual(at(d, voice), 22, accuracy: 0.001)
        _ = try d.undo()
        // locked things don't move
        try go(&d) { $0.flip(.locked, "V2"); $0.flip(.locked, "A2") }
        try go(&d) { try $0.setSpeed([c[0]], 0.5) }
        XCTAssertEqual(shape(d.project), "V1 a0+20 b20+10 a30+10 | V2 T2+3 T12+3 T24+3")
        XCTAssertEqual(at(d, voice), 20, accuracy: 0.001)
        _ = try d.undo()
        try go(&d) { $0.takeOut([c[1]], close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 | V2 T2+3 T12+3 T24+3")
    }

    func testClosingOnAHigherTrack() throws {
        var (d, c, t, voice) = try crowd()
        // the clips under it go on: they stay, and the sounds with them
        try go(&d) { $0.takeOut([t[1]], close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 | V2 T2+3 T21+3")
        XCTAssertEqual(at(d, voice), 20, accuracy: 0.001)
        _ = try d.undo()
        // nothing is under it either: all of it closes
        try go(&d) { $0.takeOut([t[1]], close: false) }
        try go(&d) { $0.carry([c[1]], by: 0, up: 1) }
        try go(&d) { $0.takeOut([c[1]], close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 | V2 T2+3 T14+3")
        XCTAssertEqual(at(d, voice), 10, accuracy: 0.001)
        // slower on V2 never tears V1
        (d, c, t, voice) = try crowd()
        try go(&d) { $0.carry([c[1]], by: 0, up: 2) }
        try go(&d) { try $0.setSpeed([c[1]], 0.5) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a20+10 | V2 T2+3 T12+3 T24+3 | V3 b10+20")
        XCTAssertEqual(at(d, voice), 20, accuracy: 0.001)
    }

    func testDraggingWithGapsClosedMovesOnlyItsTracks() throws {
        var (d, c, _, voice) = try crowd()
        try go(&d) { $0.carry([c[1]], by: 0, up: 2, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 | V2 T2+3 T12+3 T24+3 | V3 b10+10")
        XCTAssertEqual(at(d, voice), 20, accuracy: 0.001)
        _ = try d.undo()
        try go(&d) { $0.tuck([c[2]], before: c[0], on: 1, up: 0) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a10+10 b20+10 | V2 T2+3 T12+3 T24+3")
    }

    func testATransitionWithoutSpareFootage() throws {
        for up in [0, 2] {
            var (d, c, t, voice) = try crowd()
            // all of both files is used
            try go(&d) { q in for id in [c[0], c[1]] { let k = q.index(id)!; q.clips[k].sourceDuration = 10; q.clips[k].inPoint = 0; q.clips[k].outPoint = 10 } }
            if up > 0 { try go(&d) { $0.carry(Set(c), by: 0, up: up) } }
            var cut = CutTransition(); cut.duration = 0.5
            let lines = d.project.captionTracks[0].cues.count
            try go(&d) { [cut] in try $0.setCut(c[1], cut) }
            let last = d.project.footage.first { $0.clip.id == c[2] }!
            XCTAssertEqual(last.start, 19.5, accuracy: 0.001, "V\(1 + up)")
            XCTAssertNotNil(d.project.joints.first { $0.id == c[1] }?.cut, "V\(1 + up)")
            if up == 0 {
                XCTAssertEqual(at(d, t[1]), 11.5, accuracy: 0.001)
                XCTAssertEqual(at(d, t[2]), 23.5, accuracy: 0.001)
                XCTAssertEqual(at(d, voice), 19.5, accuracy: 0.001)
                XCTAssertEqual(d.project.captionTracks[0].cues.count, lines)
            }
        }
    }

    /// Pauses out of a clip of V1: a title after a pause goes as far as the words under it.
    @MainActor func testPausesOutUnderTitles() throws {
        var (d, c, _, voice) = try crowd()
        let parts = try XCTUnwrap(Silence.pieces(d.project.clipAnywhere(c[0])!, cutting: [4...6, 8...9], fade: 0))
        try go(&d) { try $0.fall(c[0], into: parts) }
        XCTAssertEqual(shape(d.project), "V1 a0+4 a4+2 a6+1 b7+10 a17+10 | V2 T2+3 T9+3 T21+3")
        XCTAssertEqual(at(d, voice), 17, accuracy: 0.001)
        // the speed as a curve: the rest makes room by the same rule
        _ = try d.undo()
        try go(&d) { $0.retime([c[0]], close: false) { $0.speedCurve = SpeedCurve.flat(0.5) } }
        XCTAssertEqual(shape(d.project), "V1 a0+20 b20+10 a30+10 | V2 T2+3 T22+3 T34+3")
    }

    func testASoundOnceMore() throws {
        var (d, _, _, voice) = try crowd()
        var b = AudioItem(file: "b.m4a", name: "b", sourceDuration: 9, start: 33, duration: 5)
        b.lane = 2
        let next = b, new = UUID()
        try go(&d) { $0.audio.append(next) }
        try go(&d) { $0.double([voice]) { _ in new } }
        XCTAssertEqual([at(d, voice), at(d, new), at(d, next.id)], [20, 30, 40])
        XCTAssertEqual(d.project.soundLanes[new], 2)
        XCTAssertEqual(d.project.audio[0].start, 0)
    }

    private func sounds(_ p: Project) -> [String] {
        let ear = p.soundLanes
        func f(_ v: Double) -> String { let r = (v * 100).rounded() / 100; return r == r.rounded() ? String(Int(r)) : String(r) }
        return p.audio.sorted { $0.start < $1.start }.map { "\($0.name) A\(ear[$0.id] ?? 0) \(f($0.start))+\(f($0.duration))" }
    }

    /// Time that closes takes the sounds along: one in the way goes to a free track, music that plays on over the place
    /// keeps its track as it is and the window says so.
    func testSoundsStayWithWhatTheyBelongTo() throws {
        var (d, c) = start()
        func s(_ n: String, _ t: Double, _ l: Double) -> AudioItem { AudioItem(file: n + ".m4a", name: n, sourceDuration: 60, start: t, duration: l) }
        try go(&d) { $0.audio = [s("x", 1, 8), s("y", 12, 3)] }
        Project.aside = .init()
        try go(&d) { $0.takeOut([c[0]], close: true) }
        XCTAssertEqual(sounds(d.project), ["x A2 1+8", "y A1 2+3"])
        XCTAssertEqual(Project.aside.gone, [d.project.audio.first { $0.name == "x" }!.id])
        XCTAssertEqual(Project.aside.stayed, [])
        _ = try d.undo()
        // music over the cut, the next song right after it: neither is torn off
        try go(&d) { $0.audio = [s("x", 1, 14), s("y", 15, 8), s("z", 27, 3)] }
        Project.aside = .init()
        try go(&d) { $0.pull(c[0], leading: false, toLength: 7, close: true) }
        XCTAssertEqual(sounds(d.project), ["x A1 1+14", "y A1 15+8", "z A1 24+3"], "what lies further goes along")
        XCTAssertEqual(Project.aside.stayed, [1])
        Project.aside = .init()
    }

    /// Slower on V2 makes room on the tracks under it too when nothing there would be torn apart, as V1 does.
    func testRoomIsMadeTheSameWay() throws {
        var (d, c) = start()
        try go(&d) { $0.overlays = []; $0.audio = [] }
        try go(&d) { $0.carry([c[1]], by: 0, up: 1) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a20+10 | V2 b10+10")
        try go(&d) { try $0.setSpeed([c[1]], 0.5) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a20+10 | V2 b10+20", "V1 begins right where it ends: together")
        _ = try d.undo()
        try go(&d) { $0.carry([c[1]], by: 3) }
        try go(&d) { $0.carry([c[2]], by: 5) }
        try go(&d) { try $0.setSpeed([c[1]], 0.5) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 a25+10 | V2 b13+20", "there is an empty place, nothing has to move")
    }

    /// The video ends with the last thing that is heard, and nobody makes a sound shorter.
    func testTheVideoLastsUntilTheLastSound() throws {
        var (d, c) = start()
        let s = AudioItem(file: "s.m4a", name: "s", sourceDuration: 10, start: 25, duration: 10)
        try go(&d) { $0.bringSounds([s], lane: 2) }
        XCTAssertEqual(d.project.duration, 35, accuracy: 0.001)
        XCTAssertEqual(d.project.audio.last?.duration, 10)
        try go(&d) { $0.takeOut([c[2]], close: true) }
        XCTAssertEqual(d.project.duration, 35, accuracy: 0.001)
        try go(&d) { $0.takeOut([s.id], close: false) }
        XCTAssertEqual(d.project.duration, 30, accuracy: 0.001, "the music still plays")
        try go(&d) { [m = d.project.audio[0].id] in $0.takeOut([m], close: false) }
        XCTAssertEqual(d.project.duration, 20, accuracy: 0.001)
        // the last clip pulled on under music: no black is added behind it
        (d, c) = start()
        try go(&d) { [m = d.project.audio[0].id] in $0.pullSound(m, leading: false, toLength: 40) }
        XCTAssertEqual(d.project.duration, 40, accuracy: 0.001)
        try go(&d) { $0.pull(c[2], leading: false, toLength: 15, close: true) }
        XCTAssertEqual(d.project.duration, 40, accuracy: 0.001)
        try go(&d) { $0.pull(c[2], leading: false, toLength: 4, close: true) }
        XCTAssertEqual(d.project.duration, 40, accuracy: 0.001)
        // a song from the iPhone that goes on after the end doesn't make the video longer by itself
        (d, c) = start()
        var p = d.project
        p.audio[0].duration = 60
        d = ProjectDoc(p)
        try go(&d) { $0.takeOut([c[2]], close: false) }
        XCTAssertLessThanOrEqual(d.project.duration, 30.001)
        try go(&d) { try $0.split([], at: 12) }
        XCTAssertLessThanOrEqual(d.project.duration, 30.001)
    }

    /// A stretch goes out of every track that isn't locked, whichever one is.
    func testAStretchOutWithV1Locked() throws {
        var (d, _) = start()
        try go(&d) { $0.flip(.locked, "V1") }
        try go(&d) { $0.takeOut(4...6, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 | V2 T10+3")
        XCTAssertEqual(sounds(d.project), ["hudba A1 0+4", "hudba A1 4+24"])
    }

    /// An empty place between sounds can be closed as between pictures.
    func testAnEmptyPlaceBetweenSounds() throws {
        var (d, _) = start()
        func s(_ n: String, _ t: Double, _ l: Double) -> AudioItem { AudioItem(file: n + ".m4a", name: n, sourceDuration: 60, start: t, duration: l) }
        try go(&d) { $0.audio = [s("x", 1, 4), s("y", 9, 3)] }
        let h = d.project.holes.filter(\.sound)
        XCTAssertEqual(h.map(\.range), [0...1, 5...9])
        try go(&d) { $0.takeOut([h[1].id], close: false) }
        XCTAssertEqual(sounds(d.project), ["x A1 1+4", "y A1 5+3"])
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+10 | V2 T12+3", "V1 plays on there")
    }

    /// A title lying on V1 between clips: an edge pulled over it cuts it, slower pushes it on, the empty clip under it is
    /// no gap.
    func testATitleOnTheFirstTrack() throws {
        var (d, c) = start()
        let t = d.project.overlays[0].id
        try go(&d) { $0.carry([t], by: 0, up: -1) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+2 T12+3 b15+5 a20+10")
        XCTAssertEqual(d.project.gaps, [])
        try go(&d) { $0.pull(c[1], leading: false, toLength: 3, close: false) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+3 T13+2 b15+5 a20+10")
        _ = try d.undo()
        try go(&d) { try $0.setSpeed([c[1]], 0.5) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+4 T14+3 b17+5 a22+10")
        _ = try d.undo()
        try go(&d) { $0.takeOut([c[1]], close: false) }
        XCTAssertEqual(d.project.gaps.count, 1)
        try go(&d) { [g = d.project.gaps] in $0.takeOut(g, close: false) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 T10+3 b13+5 a18+10")
    }

    /// The same numbers every time.
    private struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    }
    /// Many edits one after another, whatever comes: nothing is lost or lies on something else, locked tracks don't
    /// move, the way back is exact, and the file says the same.
    func testManyEditsInARow() throws {
        let rounds = ProcessInfo.processInfo.environment["TRACKS_ROUNDS"].flatMap(Int.init) ?? 12
        let first = ProcessInfo.processInfo.environment["TRACKS_FIRST"].flatMap(Int.init) ?? 1
        for seed in first..<(first + rounds) {
            var g = Dice(s: UInt64(seed)), (d, c) = start(), log: [String] = []
            let v = AudioItem(file: "v.m4a", name: "v", sourceDuration: 30, start: 11, duration: 6)
            try go(&d) { [c] q in q.audio.append(v); q.carry([c[1]], by: 3, up: 2) }
            for step in 0..<25 {
                let was = d.project, pic = was.picture, all = pic.lanes.sorted { $0.key < $1.key }.flatMap(\.value).filter { !was.locked.contains($0.id) }
                let t = (Double.random(in: 0...max(1, was.duration), using: &g) * 25).rounded() / 25, shut = Bool.random(using: &g), ids = all.map(\.id)
                guard let one = all.randomElement(using: &g) else { break }
                let lane = pic.find(one.id)!.lane, what = Int.random(in: 0..<16, using: &g), stamp = UUID.made(from: "stamp", String(seed), String(step))
                var gone: Set<UUID>? = []   // nil: something may go under something else
                defer { if (self.testRun?.failureCount ?? 0) > 0 { print("LOG \(seed)\n" + log.suffix(2).joined(separator: "\n")) } }
                log.append("\(step): \(what) \(shape(was))  \(t) \(shut) \(one.start) V\(lane) locked \(was.tracks?.locked.sorted() ?? [])")
                func say(_ s: String) -> String { "\(seed): \(s)\n" + log.suffix(3).joined(separator: "\n") + "\n-> " + shape(d.project) }
                switch what {
                case 0, 1:
                    let up = Int.random(in: -2...2, using: &g)
                    guard !was.lockedLane(max(1, lane + up)) else { continue }
                    gone = nil
                    try go(&d) { $0.carry([one.id], by: t - one.start, up: up, close: shut) }
                case 2: gone = [one.id]; try go(&d) { $0.takeOut([one.id], close: shut) }
                case 3:
                    let to = one.length * Double.random(in: 0.3...1.5, using: &g), lead = Bool.random(using: &g)
                    if !shut { gone = nil }
                    try go(&d) { $0.pull(one.id, leading: lead, toLength: to, close: shut) }
                case 4: guard one.clip(1) != nil else { continue }; try go(&d) { [s = [0.5, 0.8, 1.6, 3].randomElement(using: &g)!] in try $0.setSpeed([one.id], s, close: shut) }
                case 5:
                    guard let j = was.joints.filter({ !was.lockedLane($0.lane) }).randomElement(using: &g) else { continue }
                    var cut = CutTransition(); cut.duration = 0.6
                    let n = cut
                    try go(&d) { try $0.setCut(j.id, shut ? n : nil) }
                case 6: gone = nil; try go(&d) { $0.takeOut(t...(t + 2), close: shut) }
                case 7: guard ids.contains(where: { id in all.contains { $0.id == id && $0.start < t - 0.1 && $0.end > t + 0.1 } }) else { continue }; try go(&d) { try $0.split([], at: t) }
                case 8: if !shut { gone = nil }; try go(&d) { $0.paste([(lane: lane, piece: one)], at: t, insert: shut, copy: stamp) }
                case 9: try go(&d) { $0.paste([(lane: lane, piece: one)], at: one.end, insert: true, fill: true, copy: stamp) }
                case 10: try go(&d) { $0.flip(.locked, ["V1", "V2", "V3", "A1", "A2"].randomElement(using: &g)!) }; continue
                case 11: guard let h = was.gaps.subtracting(was.locked).sorted(by: { $0.uuidString < $1.uuidString }).first else { continue }; try go(&d) { $0.takeOut([h], close: false) }
                case 13:   // an edge of a transition pulled: nothing gets shorter
                    guard let j = was.joints.filter({ $0.cut != nil && !was.lockedLane($0.lane) }).randomElement(using: &g), let u = JoinPull(j) else { continue }
                    let n = u.pulled(leading: Bool.random(using: &g), Double.random(in: -0.5...1.5, using: &g), frame: 0.04).length
                    var cut = u.cut
                    cut.duration = n
                    let new = cut
                    try go(&d) { try $0.setCut(j.id, new) }
                    XCTAssertGreaterThan(d.project.duration, was.duration - 0.03, say("the length of a transition"))
                    let seen = d.project.joints.first { $0.id == j.id }?.span
                    XCTAssertEqual((seen?.upperBound ?? 0) - (seen?.lowerBound ?? 0), u.seen(n), accuracy: 0.03, say("a transition as long as pulled"))
                case 14:   // keyframes put there and some of them moved
                    let at = (1...4).map { one.start + one.length * (Double($0) - Double.random(in: 0...0.8, using: &g)) / 4 }
                    try go(&d) { q in for (n, t) in at.enumerated() { q.addKey(one.id, at: t, key: .made(from: stamp.uuidString, String(n))) } }
                    let before = d.project.keyMarks(one.id), some = Set(before.map(\.id).filter { _ in Bool.random(using: &g) }), by = Double.random(in: -3...3, using: &g)
                    guard !before.isEmpty else { continue }
                    let mid = d.project, room = mid.keyRoom(some)
                    try go(&d) { $0.moveKeys(some, by: by) }
                    let after = d.project.keyMarks(one.id)
                    XCTAssertEqual(after.map(\.id), before.map(\.id), say("keyframes in their order"))
                    for (x, y) in zip(before, after) { XCTAssertEqual(y.at, x.at + (some.contains(x.id) ? room.clamp(by) : 0), accuracy: 0.011, say("a keyframe")) }
                    if d.project != mid { _ = try d.undo(); XCTAssertEqual(d.project.keyMarks(one.id), before, say("keyframes back")) }
                    // (two steps: the check of the way back below is about one)
                    if d.project != was { _ = try d.undo() }
                    let k = d.project.keyMarks(one.id).map(\.id)
                    guard !k.isEmpty else { continue }
                    try go(&d) { $0.moveKeys([k[0]], by: by) }
                case 15:   // what plays inside of some, they stay where they are
                    let some = Set(ids.filter { _ in Bool.random(using: &g) } + was.audio.filter { !was.locked.contains($0.id) }.map(\.id)), by = Double.random(in: -4...4, using: &g)
                    guard was.canSlip(some) else { continue }
                    try go(&d) { $0.slip(some, by: by) }
                    // (clips that overlap for want of footage may have some now)
                    if !was.joints.contains(where: { Project.cutShape($0.cut, $0.before, $0.after).shrink > 0.001 }) { XCTAssertEqual(shape(d.project), shape(was), say("slip moves nothing")) }
                    for (x, y) in zip(was.audio, d.project.audio) { XCTAssertEqual(x.duration, y.duration, accuracy: 0.001, say("a sound is as long")) }
                default: let k = Set(ids.filter { _ in Bool.random(using: &g) }); gone = k; try go(&d) { $0.takeOut(k, close: shut) }
                }
                let now = d.project, held = was.locked, new = now.picture
                for (l, some) in new.lanes { for (a, b) in zip(some, some.dropFirst()) where b.cut == nil { XCTAssertLessThan(a.end, b.start + 0.02, say("V\(l) two on one place")) } }
                if let gone { XCTAssertTrue(Set(pic.all.map(\.id)).subtracting(gone).isSubset(of: new.all.map(\.id)), say("something is lost")) }
                for p in pic.all where held.contains(p.id) {
                    guard let n = new.find(p.id) else { XCTFail(say("lost from a locked track")); continue }
                    XCTAssertEqual(n.lane, pic.find(p.id)!.lane, say("a locked track"))
                    XCTAssertEqual(n.piece.start, p.start, accuracy: 0.02, say("a locked thing moved"))
                    XCTAssertEqual(n.piece.length, p.length, accuracy: 0.02, say("a locked thing"))
                }
                for a in was.audio where held.contains(a.id) {
                    let b = now.audio.first { $0.id == a.id }
                    for (x, y) in [(a.start, b?.start), (a.duration, b?.duration), (a.inPoint, b?.inPoint)] { XCTAssertEqual(x, y ?? -1, accuracy: 0.001, say("a locked sound")) }
                    XCTAssertEqual(was.soundLanes[a.id], now.soundLanes[a.id], say("a locked sound's track"))
                }
                XCTAssertEqual(now.duration, max(now.duration, new.all.map(\.end).max() ?? 0), accuracy: 0.05, say("the video ends before its last thing"))
                // the captions stay over what is said
                let (h, k) = (was.voiced, now.voiced), said = now.captionTracks[0].cues.flatMap(\.words)
                for w in was.captionTracks[0].cues.flatMap(\.words) {
                    guard let a = h.locate((w.start + w.end) / 2), h.locate(w.start)?.id == a.id, h.locate(w.end)?.id == a.id, let i = k.clips.firstIndex(where: { $0.id == a.id && a.src > $0.inPoint + 0.4 && a.src < $0.outPoint - 0.4 }) else { continue }
                    let there = said.filter { $0.text == w.text }.compactMap { k.locate(($0.start + $0.end) / 2) }
                    XCTAssertTrue(there.contains { $0.id == a.id && abs($0.src - a.src) < 0.2 }, say("\(w.text) is not over its speech: was \(w.start) in \(a.media) \(a.src), is \(there.map { "\($0.media) \($0.src)" }), should be about \(k.clipStarts[i])"))
                }
                let read = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(now))
                XCTAssertEqual(shape(read), shape(now), say("the file"))
                guard now != was else { continue }   // nothing changed, there is no step
                _ = try d.undo()
                XCTAssertEqual(shape(d.project), shape(was), say("back"))
                XCTAssertEqual(d.project.audio, was.audio, say("sounds back"))
                _ = try d.redo()
                if (self.testRun?.failureCount ?? 0) > 0 { return }
            }
        }
    }

    func testTheNearestFreeTrack() throws {
        var (d, c, t, voice) = try crowd()
        // over the title of the same moment, not through it
        XCTAssertEqual(d.project.nearest([c[1]], way: 1), 2)
        XCTAssertNil(d.project.nearest([c[1]], way: -1))
        XCTAssertNil(d.project.nearest([t[1]], way: -1), "V1 is full there")
        XCTAssertEqual(d.project.nearest([t[1]], way: 1), 1)
        try go(&d) { $0.carry([c[1]], by: 0, up: 2) }
        XCTAssertNil(d.project.nearest([c[1]], way: 1), "alone on the highest")
        XCTAssertEqual(d.project.nearest([c[1]], way: -1), -2)
        XCTAssertEqual(d.project.nearest([t[1]], way: -1), -1)
        try go(&d) { $0.flip(.locked, "V1") }
        XCTAssertNil(d.project.nearest([c[1]], way: -1))
        // sounds: A2 to A1 where the music plays, or further down
        XCTAssertNil(d.project.nearest([voice], way: 1))
        XCTAssertNil(d.project.nearest([voice], way: -1), "alone on the last one")
        XCTAssertEqual(d.project.nearest([d.project.audio[0].id], way: -1), 2, "past the voice")
        // a new sound doesn't come to a locked track
        try go(&d) { $0.flip(.locked, "A2") }
        XCTAssertEqual(d.project.freeSoundLane(0...3), 3)
        let new = AudioItem(file: "n.m4a", name: "n", sourceDuration: 3, start: 0, duration: 3)
        try go(&d) { $0.bringSounds([new]) }
        XCTAssertEqual(d.project.soundLanes[new.id], 3)
        XCTAssertEqual(d.project.soundLanes[voice], 2)
    }

    func testAMarkedPartGoesFromEveryTrack() throws {
        var (d, _, _, voice) = try crowd()
        try go(&d) { $0.takeOut(21...25, close: false) }
        XCTAssertEqual(shape(d.project), "V1 a0+10 b10+10 a20+1 a25+5 | V2 T2+3 T12+3 T25+2")
        XCTAssertEqual(d.project.audio.map { [$0.start, $0.end] }.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }, [[0, 21], [20, 21], [25, 30], [25, 30]])
        _ = try d.undo()
        try go(&d) { $0.takeOut(5...15, close: true) }
        XCTAssertEqual(shape(d.project), "V1 a0+5 b5+5 a10+10 | V2 T2+3 T14+3")
        XCTAssertEqual(at(d, voice), 10, accuracy: 0.001)
        XCTAssertEqual(d.project.duration, 20, accuracy: 0.001)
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

    /// The playhead stands on frames and a cut made by the words doesn't: next to a cut is on it, nothing gets lost.
    func testInsertingRightNextToACut() {
        var p = Project(name: "Cut")
        func clip(_ m: String, _ long: Double) -> Clip { var c = Clip(mediaFile: m, sourceDuration: 60); c.outPoint = long; return c }
        p.clips = [clip("a", 20.515), clip("b", 1.95), clip("c", 8)]
        for at in [20.520, 20.515, 20.5] {
            var q = p
            q.bring([clip("new", 4)], at: at, lane: 1, insert: true)
            XCTAssertEqual(q.clips.map(\.mediaFile), ["a", "new", "b", "c"], "at \(at)")
            XCTAssertEqual(q.duration, p.duration + 4, accuracy: 0.001)
        }
    }
}
