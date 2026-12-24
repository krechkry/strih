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
}

private extension Project {
    var overlayTrackOrder: [Int] { Dictionary(grouping: overlays) { $0.track ?? -1 }.sorted { $0.key < $1.key }.compactMap { $0.value.first?.lane } }
}
struct SystemLike: RandomNumberGenerator {
    var s: UInt64
    init(seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
}
