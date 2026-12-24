import AVFoundation
import XCTest
@testable import Bombocut

/// A podcast from more cameras and microphones: what is cut out goes from all of them, a change of the camera is one
/// edge, and nothing slips, however many cuts there are.
final class RigTests: XCTestCase {
    static let long = 600.0

    /// Two microphones and three cameras, everybody started at another moment and has a clock of his own.
    static func parts() -> [Rig.Part] {
        func part(_ f: String, _ mic: Bool, _ n: Int, at: Double, _ length: Double, _ ppm: Double) -> Rig.Part {
            var p = Rig.Part(file: f, name: f, length: length, isMic: mic, number: n)
            (p.at, p.rate, p.how, p.sure, p.heard) = (at, 1 + ppm / 1e6, Rig.Part.sound, 1, mic)
            return p
        }
        return [part("c1", false, 1, at: -5, 620, -35), part("c2", false, 2, at: 20, 560, 52), part("c3a", false, 3, at: 3, 200, 80), part("c3b", false, 3, at: 3 + 200 / 1.00008, 400, 80),
                part("m1", true, 1, at: 0, long, 0), part("m2", true, 2, at: 4, 590, 18)]
    }
    static func project() -> Project {
        var p = Project(name: "Podcast")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.layRig(parts(), made: [:])
        return p
    }

    /// Everything of the podcast that plays at a place says the same moment of the talk.
    private func check(_ p: Project, _ file: StaticString = #filePath, _ line: UInt = #line) {
        let by = Dictionary(uniqueKeysWithValues: p.rig!.parts.map { ($0.file, $0) })
        struct Bit { var from, to, clock: Double; var what: String }
        var some: [Bit] = []
        for (c, s) in zip(p.clips, p.clipStarts) where !c.isGap { some.append(Bit(from: s, to: s + c.duration, clock: by[c.mediaFile]!.clock(c.inPoint), what: "V1")) }
        for o in p.overlays { let c = o.asClip(canvas: p.canvas.aspect)!; some.append(Bit(from: o.start, to: o.end, clock: by[c.mediaFile]!.clock(c.inPoint), what: "V\(o.lane ?? 0)")) }
        for a in p.audio { some.append(Bit(from: a.start, to: a.end, clock: by[a.file]!.clock(a.inPoint), what: "A\(a.lane ?? 0)")) }
        some.sort { $0.from < $1.from }
        var worst = 0.0, live: [Bit] = []
        for b in some {
            live.removeAll { $0.to <= b.from + 0.001 }
            for l in live { worst = max(worst, abs(l.clock + b.from - l.from - b.clock)) }
            live.append(b)
        }
        XCTAssertLessThan(worst, 0.0005, "slipped", file: file, line: line)
        XCTAssertTrue(p.isInStep, "the app thinks it slipped", file: file, line: line)
        // on one track nothing lies over anything
        for (_, row) in Dictionary(grouping: some, by: \.what) { for (a, b) in zip(row, row.dropFirst()) { XCTAssertLessThan(a.to, b.from + 1e-6, file: file, line: line) } }
    }

    func testEverybodyOnATrack() {
        let p = Self.project()
        XCTAssertEqual(p.duration, Self.long, accuracy: 0.001)
        XCTAssertEqual(p.clips.map(\.mediaFile), ["c1"])
        XCTAssertEqual(p.clips[0].inPoint, 5 * (1 - 35e-6), accuracy: 1e-6)
        XCTAssertEqual(Set(p.overlays.compactMap(\.lane)), [2, 3])
        XCTAssertTrue(p.overlays.allSatisfy { $0.isOff && $0.volume == 0 })
        XCTAssertEqual(p.overlays.filter { $0.lane == 3 }.count, 2)
        XCTAssertEqual(p.overlayTrackOrder, [3, 2])
        XCTAssertEqual(p.audio.map(\.lane), [1, 2])
        XCTAssertEqual(p.rigShots, [.init(from: 0, to: 600, camera: 1)])
        XCTAssertEqual(p.rigSpans.count, 1)
        check(p)
    }

    func testAChangeOfCameraIsOneEdge() {
        var p = Self.project()
        p.show(camera: 2, 100...200)
        p.show(camera: 3, 200...250)
        XCTAssertEqual(p.rigShots.map(\.camera), [1, 2, 3, 1])
        XCTAssertEqual(p.overlays.filter { $0.lane == 2 }.count, 3)
        check(p)
        // moved by the hand: both cameras at that place go along, nothing shows through
        p.moveSwitch(at: 200, to: 190)
        XCTAssertEqual(p.rigShots.map { ($0.from * 10).rounded() / 10 }, [0, 100, 190, 250])
        p.moveSwitch(at: 190, to: 230)
        XCTAssertEqual(p.rigShots.map { ($0.from * 10).rounded() / 10 }, [0, 100, 230, 250])
        check(p)
        // back to one camera: the pieces are whole again
        p.show(camera: 1, 0...600)
        XCTAssertEqual(p.overlays.count, 3)
        XCTAssertEqual(p.rigShots.count, 1)
        let q = Self.project()
        XCTAssertEqual(p.overlays.map(\.start), q.overlays.map(\.start))
        for (a, b) in zip(p.overlays, q.overlays) { XCTAssertEqual(a.duration, b.duration, accuracy: 1e-6) }
    }

    func testACutGoesFromAll() {
        var p = Self.project()
        p.show(camera: 2, 100...200)
        p.captionTracks = [Captions(language: "cs", words: (0..<600).map { CaptionWord(text: "s\($0)", start: Double($0) + 0.1, end: Double($0) + 0.8) }, cues: [], style: CaptionStyle())]
        p.captionTracks[0].recut()
        p.cutThrough([50...60, 150...160.5])
        XCTAssertEqual(p.duration, 579.5, accuracy: 0.001)
        XCTAssertEqual(p.rigShots, [.init(from: 0, to: 90, camera: 1), .init(from: 90, to: 179.5, camera: 2), .init(from: 179.5, to: 579.5, camera: 1)])
        check(p)
        let w = p.captionTracks[0].words
        XCTAssertFalse(w.contains { ["s50", "s59", "s150", "s160"].contains($0.text) && $0.text != "s160" })
        XCTAssertEqual(w.first { $0.text == "s60" }!.start, 50.1, accuracy: 0.001)
        XCTAssertEqual(w.first { $0.text == "s200" }!.start, 179.6, accuracy: 0.001)
        XCTAssertEqual(p.captionTracks[0].cues.flatMap(\.words).count, w.count)
        // and one more over the edge of the last ones
        p.cutThrough([49...51])
        check(p)
        XCTAssertEqual(p.duration, 577.5, accuracy: 0.001)
    }

    /// Thousands of cuts and changes at odd places.
    func testNothingSlipsAfterThousandsOfCuts() {
        var g = SystemLike(seed: 7), p = Self.project(), t = 0.0, shots: [Project.RigShot] = []
        while t < 600 { let d = Double.random(in: 0.7...6, using: &g); shots.append(.init(from: t, to: min(600, t + d), camera: Int.random(in: 1...3, using: &g))); t += d }
        p.show(shots)
        check(p)
        for _ in 0..<6 {
            var cuts: [ClosedRange<Double>] = [], at = 0.0
            while at < p.duration { at += Double.random(in: 0.05...2, using: &g); let d = Double.random(in: 0.01...0.5, using: &g); if at + d < p.duration { cuts.append(at...(at + d)) }; at += d }
            let was = p.duration
            p.cutThrough(cuts)
            check(p)
            XCTAssertLessThan(p.duration, was)
            let end = max(p.overlays.map(\.end).max() ?? 0, p.audio.map(\.end).max() ?? 0)
            XCTAssertEqual(end, p.duration, accuracy: 0.02)
        }
    }

    func testTheEdgesOfTheTalk() {
        var p = Self.parts()
        XCTAssertEqual(Project.rigRange(p), 0...600)
        // the microphone was switched on ten minutes late: nothing of the talk is lost, the camera is heard till then
        for k in p.indices where p[k].isMic { p[k].at! += 300; p[k].length -= 300 }
        let r = Project.rigRange(p)!
        XCTAssertEqual(r.lowerBound, -5)
        var q = Project(name: "")
        q.layRig(p, made: [:])
        XCTAssertEqual(Set(q.audio.map(\.file)), ["c1", "m1", "m2"])
        check(q)
    }

    func testFilesOfOneCamera() {
        func f(_ n: String, _ l: Double, _ t: Double, sound: Bool = false) -> RigAlign.File { .init(file: n, name: n, isSound: sound, length: l, aspect: sound ? nil : 1.78, taken: Date(timeIntervalSince1970: t)) }
        // two cameras that both name their files C0001, each cut its recording in two; one recorder with a mix and tracks
        let files = [f("C0001", 100, 0), f("C0002", 80, 100), f("ZOOM0001_LR", 200, 0, sound: true), f("ZOOM0001_Tr1", 200, 0, sound: true), f("ZOOM0001_Tr2", 200, 0, sound: true), f("DSC_0100", 190, 0)]
        var lines: [String: Aligning.Line] = ["C0001": .init(at: 5, sure: 1), "ZOOM0001_LR": .init(sure: 1), "ZOOM0001_Tr1": .init(at: 0.0002, sure: 0.8), "DSC_0100": .init(at: 2, sure: 1)]
        let (l, how) = RigAlign.follow(files, lines, [:])
        XCTAssertEqual(l["C0002"]!.at, 105, accuracy: 0.001)
        XCTAssertEqual(how["C0002"], Rig.Part.next)
        XCTAssertEqual(l["ZOOM0001_Tr2"]?.at, l["ZOOM0001_Tr1"]?.at)
        lines = l
        let p = RigAlign.parts(files, lines, [:], how: how), by = Dictionary(uniqueKeysWithValues: p.map { ($0.file, $0) })
        XCTAssertEqual(by["C0001"]!.number, by["C0002"]!.number)
        XCTAssertNotEqual(by["C0001"]!.number, by["DSC_0100"]!.number)
        XCTAssertFalse(by["ZOOM0001_LR"]!.heard, "the mix would be heard twice")
        XCTAssertTrue(by["ZOOM0001_Tr1"]!.heard && by["ZOOM0001_Tr2"]!.heard)
        XCTAssertNotEqual(by["ZOOM0001_Tr1"]!.number, by["ZOOM0001_Tr2"]!.number)
        // one camera and nothing else
        let one = [f("C0003", 60, 200), f("C0001", 100, 0), f("C0002", 100, 100)], (m, _) = RigAlign.follow(one, [:], [:])
        XCTAssertEqual([m["C0001"]!.at, m["C0002"]!.at, m["C0003"]!.at], [0, 100, 200])
        // a film nobody knows anything about stays where it is
        XCTAssertNil(RigAlign.follow(files + [f("IMG_1", 50, 9000)], lines, [:]).lines["IMG_1"])
    }

    /// The longest recording is of something else, and the talk went on after a break: neither may lose the podcast.
    func testStrangersAndABreak() {
        func f(_ n: String, _ l: Double, _ t: Double, sound: Bool = false) -> RigAlign.File { .init(file: n, name: n, isSound: sound, length: l, aspect: sound ? nil : 1.78, taken: Date(timeIntervalSince1970: t)) }
        let files = [f("other", 9000, 0), f("a1", 600, 100), f("m1", 700, 90, sound: true), f("a2", 500, 5000), f("b2", 520, 5001), f("m2", 540, 4990, sound: true), f("song", 5000, 0, sound: true)]
        let one: [String: Aligning.Line] = ["m1": .init(sure: 1), "a1": .init(at: 20, sure: 1)], two: [String: Aligning.Line] = ["m2": .init(sure: 1), "a2": .init(at: 10, sure: 1), "b2": .init(at: 11, sure: 1)]
        let l = RigAlign.inRow([["other": .init(sure: 1)], ["song": .init(sure: 1)], two, one], files)
        XCTAssertEqual(Set(l.keys), ["m1", "a1", "m2", "a2", "b2"])
        XCTAssertEqual(l["m2"]!.at, 700, accuracy: 0.001)
        XCTAssertEqual(l["b2"]!.at - l["a2"]!.at, 1, accuracy: 0.001)
        XCTAssertEqual(Set(RigAlign.inRow([["other": .init(sure: 1)], one], files).keys), ["m1", "a1"])
        // nobody hears anybody: the longest is something to begin with
        XCTAssertEqual(Set(RigAlign.inRow([["a1": .init(sure: 1)], ["other": .init(sure: 1)]], files).keys), ["other"])
    }

    /// What a hand can do on the timeline: a cut, a switch and a video in front of it all are fine, a thing moved alone isn't.
    func testNothingMovesAlone() throws {
        var p = Self.project()
        p.show(camera: 2, 100...130)
        p.cutThrough([200...210])
        XCTAssertTrue(p.isInStep)
        let all = p.clips.filter { !$0.isGap }.map(\.id) + p.overlays.map(\.id) + p.audio.map(\.id)
        for id in all {
            var q = p
            q.carry(all: [id], by: 5)
            XCTAssertFalse(q.isInStep, "moved alone")
            q = p
            q.carry(all: [id], by: -0.2)
            if q != p, q.rigSpans.first?.from == p.rigSpans.first?.from { XCTAssertFalse(q.isInStep, "moved a little") }
        }
        var q = p
        try q.setSpeed([q.clips[0].id], 2)
        XCTAssertFalse(q.isInStep, "faster")
        q = p
        q.editClips([q.clips[0].id]) { $0.inPoint += 1; $0.outPoint += 1 }
        XCTAssertFalse(q.isInStep, "slipped inside")
        // a cut with nothing picked goes through all of them, then the piece can go
        q = p
        try q.split([], at: 50)
        try q.split([], at: 60)
        XCTAssertTrue(q.isInStep)
        XCTAssertTrue(q.isRigged)
        XCTAssertEqual(q.duration, p.duration, accuracy: 0.001)
        let piece = zip(q.clips, q.clipStarts).first { abs($0.1 - 50) < 0.01 }!.0
        XCTAssertEqual(piece.duration, 10, accuracy: 0.01)
        XCTAssertEqual(q.audio.filter { abs($0.start - 50) < 0.01 }.count, 2)
        q.cutThrough(q.rigDelete([piece.id]).talk)
        XCTAssertEqual(q.duration, p.duration - 10, accuracy: 0.01)
        check(q)
        // all of them at once, and something in front of them
        q = p
        q.carry(all: Set(all), by: 8)
        XCTAssertTrue(q.isInStep, "all of it moved")
        q = p
        q.bring([Clip(mediaFile: "intro", sourceDuration: 6)], at: 0, lane: 1, insert: true)
        XCTAssertTrue(q.isInStep, "an intro")
        XCTAssertEqual(q.duration, p.duration + 6, accuracy: 0.01)
        q = p
        let edge = q.overlays.filter { $0.lane == 2 }.sorted { $0.start < $1.start }
        q.moveCut(edge[0].id, edge[1].id, by: 1)
        XCTAssertTrue(q.isInStep, "a change of the camera moved")
    }

    /// Delete by what it is a piece of, and what a person took out of a microphone stays out.
    func testDelete() {
        var p = Self.project()
        p.show(camera: 2, 100...130)
        p.cutThrough([200...210])
        let v1 = p.clips.filter { !$0.isGap }.map(\.id), on = p.overlays.filter { !$0.isOff }, off = p.overlays.filter(\.isOff), long = p.duration
        XCTAssertEqual(p.rigDelete([v1[0]]).talk.count, 1)
        XCTAssertEqual(p.rigDelete(Set(on.map(\.id))).pictures.map(\.camera), on.map { p.rigCamera($0.id)! })
        XCTAssertEqual(p.rigDelete([off[0].id]).hidden, 1)
        let m = p.audio.filter { $0.file == "m1" }.sorted { $0.start < $1.start }
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(p.rigDelete([m[0].id]).sounds, [m[0].id])
        p.takeOut([m[0].id], close: false)
        p.quietRig()
        XCTAssertEqual(p.duration, long, accuracy: 0.001)
        XCTAssertTrue(p.rig!["m1"]!.heard)
        check(p)
        p.hear("m2", false)
        p.hear("m2", true)
        XCTAssertEqual(p.audio.filter { $0.file == "m1" }.map(\.id), [m[1].id], "the other microphone is as it was left")
        XCTAssertEqual(p.audio.filter { $0.file == "m2" }.count, 2)
        check(p)
        p.takeOut([m[1].id], close: false)
        p.quietRig()
        XCTAssertFalse(p.rig!["m1"]!.heard)
    }

    /// A wrong clock is put right where it is quiet, often enough, and every stretch is right in its middle.
    func testQuietMoments() {
        var h = Aligning.Heard()
        for k in 0..<36_000 { h.levels.append(k % 73 == 40 ? -60 : Float(k % 7) - 20) }
        let r = RigAlign.rests(h, 1.00005)!
        XCTAssertEqual(r.count, 36)
        XCTAssertTrue(r.allSatisfy { Int($0 * 10) % 73 == 40 })
        XCTAssertNil(RigAlign.rests(h, 1.000001), "3.6 ms in an hour is nothing")
        var a = AudioItem(file: "m", name: "m", sourceDuration: 3600, start: 10, duration: 3000)
        (a.inPoint, a.speed) = (100, 1.00005)
        let bits = RigSound.bits(a, r)
        XCTAssertGreaterThan(bits.count, 25)
        XCTAssertEqual(bits.first!.start, 10)
        XCTAssertEqual(bits.last!.end, 3010, accuracy: 1e-6)
        for b in bits {
            for t in [b.start, b.end] {
                let plays = b.inPoint + t - b.start, should = 100 + (t - 10) * 1.00005
                XCTAssertEqual(plays, should, accuracy: 0.005)
            }
        }
        XCTAssertEqual(RigSound.bits(a, []).count, 1)
        a.speed = 1
        XCTAssertEqual(RigSound.bits(a, r), [.init(start: 10, end: 3010, inPoint: 100, up: true, down: true)])
    }

    /// Another camera and a microphone come when the podcast is cut already.
    func testMoreOfThemLater() {
        let all = Self.parts(), first = all.filter { ["c1", "m1"].contains($0.file) }
        var p = Project(name: "")
        p.layRig(first, made: [:])
        p.cutThrough([10...20, 100...130])
        let long = p.duration
        p.joinRig(all, made: [:])
        XCTAssertEqual(p.duration, long, accuracy: 0.001)
        XCTAssertEqual(p.rig?.cameras, [1, 2, 3])
        XCTAssertEqual(p.rigShots.map(\.camera), [1])
        XCTAssertEqual(Set(p.audio.map(\.file)), ["m1", "m2"])
        check(p)
        // one of them is muted, the cuts stay
        p.hear("m2", false)
        XCTAssertEqual(Set(p.audio.map(\.file)), ["m1"])
        XCTAssertEqual(p.audio.count, 3)
        check(p)
    }

    func testByHand() {
        var parts = Self.parts()
        let k = parts.firstIndex { $0.file == "c2" }!
        (parts[k].at, parts[k].how) = (nil, Rig.Part.lost)
        var p = Project(name: "")
        p.layRig(parts, made: [:])
        p.cutThrough([10...20])
        XCTAssertFalse(p.isTriedOut("c2"))
        p.tryOut("c2", at: 50, made: nil)
        XCTAssertTrue(p.isTriedOut("c2"))
        let i = p.overlays.firstIndex { $0.clip?.clip.mediaFile == "c2" }!
        XCTAssertFalse(p.overlays[i].isOff, "it has to be seen while it is moved")
        p.overlays[i].start = 30
        // thirty seconds in, ten of them cut out before it
        XCTAssertEqual(p.triedOut("c2")!, 40, accuracy: 0.001)
        p.settle("c2", at: 40, made: nil)
        XCTAssertFalse(p.isTriedOut("c2"))
        XCTAssertEqual(p.rig?.parts.first { $0.file == "c2" }?.at, 40)
        XCTAssertEqual(p.rig?.cameras.count, 3)
        check(p)
    }

    /// Camera 1 stopped in the middle: the other one is seen there, also after camera 1 was asked for.
    func testNothingIsBlackWhileSomebodyFilms() {
        var parts = Self.parts()
        parts[0].length = 300
        var p = Project(name: "")
        p.layRig(parts, made: [:])
        XCTAssertEqual(p.rigShots.map(\.camera), [1, 2, 3])
        XCTAssertEqual(p.rigShots.last!.to, 600, accuracy: 0.01)
        p.show(camera: 1, 200...400)
        XCTAssertEqual(p.rigShots.map(\.camera), [1, 2, 3])
        check(p)
    }

    /// Cutting never leaves a camera for a blink, nor two frames between two cuts.
    func testCutsLeaveNoFlashes() {
        var p = Self.project()
        p.show(camera: 2, 100...110)
        p.show(camera: 3, 110...130)
        p.cutThrough([100.2...109.95])
        XCTAssertEqual(p.rigShots.map(\.camera), [1, 3, 1])
        XCTAssertEqual(p.rigShots[1].from, 100.25, accuracy: 0.001)
        check(p)
        let n = p.clips.count
        p.cutThrough([200...210, 210.04...220])
        XCTAssertEqual(p.clips.count, n + 1)
        p.cutThrough([190...199.96])
        XCTAssertEqual(p.clips.count, n + 1)
        check(p)
        // a quick change somebody made stays when something else is cut
        p.show(camera: 2, 300...300.3)
        p.cutThrough([400...410])
        XCTAssertEqual(p.rigShots.filter { $0.camera == 2 }.count, 1)
    }

    /// The same from a model: what changes the time goes through everything, what would move one alone is refused.
    @MainActor func testCommands() throws {
        var p = Project(name: "")
        try p.apply(.cameras(Self.parts(), made: [:], fresh: true))
        XCTAssertEqual(p.rigShots.map(\.camera), [1])
        XCTAssertThrowsError(try p.apply(.cameras(Self.parts(), made: [:], fresh: true)))
        try p.apply(.show(media: "m1", [.init(camera: 2, from: 100, to: 120), .init(camera: 3, from: 120, to: 130)]))
        XCTAssertEqual(p.rigShots.map(\.camera), [1, 2, 3, 1])
        p.setParts([VideoPart(name: "One", start: 0), VideoPart(name: "Two", start: 200)])
        // m2 began four seconds later and its clock runs otherwise
        try p.apply(.cut(media: "m2", from: 46, to: 56))
        XCTAssertEqual(p.duration, 590, accuracy: 0.01)
        XCTAssertEqual(p.rigShots[1].from, 90, accuracy: 0.01)
        XCTAssertEqual(p.parts?.last?.start ?? 0, 190, accuracy: 0.01)
        check(p)
        XCTAssertThrowsError(try p.apply(.show(media: "m1", [.init(camera: 4, from: 1, to: 9)])))
        XCTAssertThrowsError(try p.apply(.trim(clip: p.clips[0].id, side: .end, to: 20)))
        XCTAssertThrowsError(try p.apply(.cut(media: "stranger", from: 1, to: 9)))
        XCTAssertThrowsError(try p.apply(.cut(media: "m1", from: 0, to: 600)))
        try p.apply(.hear(media: "m2", false))
        XCTAssertEqual(Set(p.audio.map(\.file)), ["m1"])
        XCTAssertThrowsError(try p.apply(.hear(media: "m1", false)))
        try p.apply(.delete(clip: p.clips[1].id))
        XCTAssertEqual(p.duration, 50, accuracy: 0.05)
        check(p)
        XCTAssertNotNil(try? JSONDecoder().decode(EditCommand.self, from: JSONEncoder().encode(EditCommand.cameras(Self.parts(), made: [:], fresh: true))))
    }

    /// Sorting the timeline leaves the cameras and microphones where they are.
    @MainActor func testTidyKnowsThem() {
        var p = Self.project()
        p.show(camera: 2, 100...110)
        p.cutThrough([200...210])
        let q = p.tidied().project
        XCTAssertEqual(q.rigShots, p.rigShots)
        XCTAssertEqual(Set(q.overlays.map { "\($0.id) \($0.lane ?? 0)" }), Set(p.overlays.map { "\($0.id) \($0.lane ?? 0)" }))
        XCTAssertEqual(Set(q.audio.map { "\($0.id) \($0.lane ?? 0)" }), Set(p.audio.map { "\($0.id) \($0.lane ?? 0)" }))
    }

    /// A microphone in pieces is one sound in the mix.
    @MainActor func testTheMixOfPieces() throws {
        var p = Self.project()
        p.cutThrough([100...110, 200...210])
        XCTAssertEqual(p.ears.count, 2)
        XCTAssertTrue(p.mixInputs.isEmpty)
        func source(_ e: Project.Ear, _ lufs: Double) -> AutoMixSource {
            AutoMixSource(id: e.id, isClip: false, name: e.name, guessed: .dialogue, category: .dialogue, lufs: lufs, speechLUFS: lufs, peakLUFS: lufs + 3, span: TimeSpan(start: 0, end: 500), speech: [], before: 1)
        }
        try p.apply(.mix(AutoMixState(settings: AutoMixSettings(), sources: [source(p.ears[0], -16), source(p.ears[1], -26)], ducks: [])))
        XCTAssertFalse(p.mixIsOld)
        let by = Dictionary(grouping: p.audio, by: \.file).mapValues { Set($0.map(\.volume)) }
        XCTAssertTrue(by.values.allSatisfy { $0.count == 1 })
        XCTAssertEqual(20 * log10(by["m2"]!.first! / by["m1"]!.first!), 10, accuracy: 0.1)
        p.cutThrough([300...310])
        XCTAssertFalse(p.mixIsOld, "cutting doesn't change how loud a microphone is")
    }

    /// A short clip out of the podcast: one row of pictures, the sound under it.
    func testAClipOutOfIt() {
        var p = Self.project()
        p.show(camera: 2, 100...110)
        p.show(camera: 3, 110...120)
        p.leaveRig(only: 95...125)
        p.flattenRig()
        XCTAssertNil(p.rig)
        XCTAssertTrue(p.overlays.isEmpty)
        XCTAssertEqual(p.clips.map(\.mediaFile), ["c1", "c2", "c3a", "c1"])
        XCTAssertEqual(p.clips.map(\.duration).reduce(0, +), 30, accuracy: 0.001)
        XCTAssertEqual(Set(p.clips.map(\.id)).count, 4)
        XCTAssertTrue(p.clips.allSatisfy { !$0.isOff })
        XCTAssertEqual(p.audio.map(\.duration), [30, 30])
    }

    /// A sound file with a short click at every whole second and a half of the common clock.
    private func clicks(_ part: Rig.Part) throws {
        let rate = 16_000.0, n = Int(part.length * rate), url = Paths.mediaURL(part.file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        let x = b.floatChannelData![0]
        for i in 0..<n { x[i] = 0 }
        for c in Int(part.at!)...Int(part.end!) {
            let at = Int(part.own(Double(c) + 0.5) * rate)
            for i in 0..<24 where at + i >= 0 && at + i < n { x[at + i] = i % 2 == 0 ? 0.8 : -0.8 }
        }
        let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
        try f.write(from: b)
    }
    /// When something clicks in the finished sound.
    private func heard(_ p: Project) async throws -> (at: [Double], tracks: Int) {
        let b = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 320, height: 180), fps: 25)
        let sounds = try await b.composition.loadTracks(withMediaType: .audio), r = try AVAssetReader(asset: b.composition)
        let o = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                                                                                  AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false])
        o.audioMix = b.audioMix
        r.add(o)
        XCTAssertTrue(r.startReading())
        var out: [Double] = [], n = 0
        while let s = o.copyNextSampleBuffer() {
            guard let d = CMSampleBufferGetDataBuffer(s) else { continue }
            var some = [Float](repeating: 0, count: CMBlockBufferGetDataLength(d) / 4)
            CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: some.count * 4, destination: &some)
            for v in some { if abs(v) > 0.25, Double(n) / 48_000 - (out.last ?? -1) > 0.02 { out.append(Double(n) / 48_000) }; n += 1 }
        }
        XCTAssertEqual(r.status, .completed)
        return (out, sounds.count)
    }

    /// Hundreds of pieces of two microphones, one with a clock that runs wrong: heard where they belong, from one track each.
    /// A tone at the end of a long recording is where it was, however the pieces of the file are cut.
    func testSlowerSoundLosesNoTime() async throws {
        for (own, rate) in [(48_000.0, 8000.0), (44_100, 8000), (44_100, 16_000), (8000, 16_000)] {
            let long = 400.0, all = Int(long * own)
            var s = Aligning.Slower(own: own, rate: rate, start: 5), out: [Float] = [], first: Double?, k = 0, jump = 0.0
            func each(_ x: [Float], _ t: Double) {
                if first == nil { first = t }
                jump = max(jump, abs(t - 5 - Double(out.count) / rate))
                out += x
            }
            while k < all {
                let n = min(1 + (k * 7919) % 5003, all - k)
                s.eat((k..<(k + n)).map { Float(sin(2 * .pi * 300 * Double($0) / own)) }, each)
                k += n
            }
            s.end(each)
            XCTAssertEqual(first, 5)
            XCTAssertLessThan(jump, 1e-6)
            XCTAssertEqual(Double(out.count), long * rate, accuracy: 1, "\(own) to \(rate)")
            let end = out.count - 2000, turn: Double = 2 * Double.pi * 300 / rate
            var off = 0.0
            for i in end..<(end + 1500) { off = max(off, abs(Double(out[i]) - sin(turn * Double(i)))) }
            XCTAssertLessThan(off, 0.02, "\(own) to \(rate)")
        }
        // a real file
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let f = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 48_000)!
        b.frameLength = 48_000
        for i in 0..<48_000 { for c in 0..<2 { b.floatChannelData![c][i] = Float(sin(2 * .pi * 300 * Double(i) / 48_000)) } }
        try { let w = try AVAudioFile(forWriting: url, settings: f.settings); for _ in 0..<300 { try w.write(from: b) } }()
        var heard = 0, last: [Float] = []
        try await Aligning.read(url, rate: 8000) { x, _ in heard += x.count; last = x }
        XCTAssertEqual(heard, 300 * 8000)
        XCTAssertEqual(last.max() ?? 0, 1, accuracy: 0.02)
    }

    func testTheSoundOfHundredsOfPieces() async throws {
        let id = UUID().uuidString
        var parts: [Rig.Part] = []
        for (k, ppm) in [0.0, 200].enumerated() {
            var p = Rig.Part(file: "rig-\(id)-\(k).caf", name: "M\(k)", length: 300, isMic: true, number: k + 1)
            (p.at, p.rate, p.heard) = (k == 0 ? 0 : -3.2, 1 + ppm / 1e6, true)
            if ppm > 0 { p.rests = stride(from: 13.0, to: 290, by: 25).map { p.own($0) } }   // (between the clicks)
            try clicks(p)
            parts.append(p)
        }
        defer { for p in parts { try? FileManager.default.removeItem(at: Paths.mediaURL(p.file)) } }
        var p = Project(name: "")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.rig = Rig(Rig.podcast, parts)
        p.clips = [.rigHole(290, "all")]
        p.laySounds([.init(from: 0, to: 290, clock: 0)])
        for cut in [false, true] {
            if cut { p.cutThrough((0..<140).map { Double($0) * 2 + 0.7...Double($0) * 2 + 1.1 }) }   // between the clicks
            for only in 0...1 {
                var q = p
                for k in q.audio.indices where q.audio[k].file != parts[only].file { q.audio[k].disabled = true }
                let (at, tracks) = try await heard(q)
                XCTAssertEqual(tracks, 1)
                let halves: [Double] = (0..<290).map { Double($0) + 0.5 }
                var want: [Double] = []
                for s in q.rigSpans { for h in halves where h > s.clock && h < s.clock + s.length { want.append(s.from + h - s.clock) } }
                XCTAssertEqual(at.count, want.count)
                let off = zip(at, want).map { abs($0 - $1) }.max() ?? 1
                print("BENCH pieces \(q.audio.filter { !$0.isOff }.count) microphone \(only) off \(off * 1000) ms")
                XCTAssertLessThan(off, only == 0 ? 0.0005 : 0.003)   // (a wrong clock is put right every 5 ms)
            }
        }
    }
}

private extension Project {
    var overlayTrackOrder: [Int] { Dictionary(grouping: overlays) { $0.track ?? -1 }.sorted { $0.key < $1.key }.compactMap { $0.value.first?.lane } }
}
struct SystemLike: RandomNumberGenerator {
    var s: UInt64
    init(seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
}
