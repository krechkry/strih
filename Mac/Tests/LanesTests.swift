import XCTest
@testable import Bombocut

/// The heads of the tracks: what they are called, how high they are and where the line between pictures and sounds is.
final class LanesTests: XCTestCase {
    override func setUp() { Tongue.czech = false; TrackKind.heard = { ["s": .voice, "m": .music, "x": .sounds][$0.prefix(1)] } }
    override func tearDown() { Tongue.czech = AppLanguage.current == "cs"; TrackKind.heard = { _ in nil } }

    private typealias T = TidyTests
    private func arrow(_ lane: Int, _ t: Double, _ d: Double) -> Overlay { T.layer(.sticker("arrow", color: RGBA(r: 1, g: 1, b: 1, a: 1)), lane, t, d) }
    private func names(_ p: Project) -> [String] {
        let s = p.sorts(), pic = p.picture, ear = p.soundLanes
        return (1...max(1, pic.top)).map { s.name($0) } + (1...max(1, ear.values.max() ?? 1)).map { s.name($0, sound: true) }
    }

    // MARK: Names

    func testNamesByWhatIsThere() {
        XCTAssertEqual(names(Project(name: "x")), ["Video", "Sound"])
        let p = T.project([T.clip("a", 60)], [T.shot(2, 0, 5), T.text(3, 0, 5), T.shot(4, 0, 5), arrow(5, 0, 5), T.text(6, 0, 2), arrow(6, 3, 2), T.layer(.image(file: "i.png"), 7, 0, 5), T.layer(.adjustment, 8, 0, 5)],
                          [T.sound("s", 1, 0, 5), T.sound("m", 2, 0, 5), T.sound("m", 3, 0, 5), T.sound("x", 4, 0, 5)])
        XCTAssertEqual(names(p), ["Video", "B-roll", "Texts", "B-roll 2", "GIFs", "Texts and GIFs", "Photos", "Adjustments", "Voice", "Music", "Music 2", "Sounds"])
        Tongue.czech = true
        XCTAssertEqual(names(p), ["Video", "Ilustrační", "Texty", "Ilustrační 2", "GIFy", "Texty a GIFy", "Fotky", "Vrstvy úprav", "Komentář", "Hudba", "Hudba 2", "Zvuky"])
    }

    func testWhatTakesTheMostGivesTheName() {
        var p = T.project([T.clip("a", 60)], [T.shot(2, 0, 5), T.text(2, 6, 3), T.text(2, 10, 3)], [T.sound("m", 1, 0, 30), T.sound("x", 1, 31, 1), T.sound("x", 1, 33, 1)])
        XCTAssertEqual(names(p), ["Video", "Texts", "Music"])
        XCTAssertNil(p.sorts().kind(2))
        // moved along nothing changes, taken away it does
        p.overlays[1].start = 20
        XCTAssertEqual(names(p), ["Video", "Texts", "Music"])
        p.overlays.removeAll { $0.start == 20 }
        XCTAssertEqual(names(p), ["Video", "B-roll", "Music"])
        // a track in between with nothing on it
        XCTAssertEqual(names(T.project([T.clip("a", 9)], [T.text(3, 0, 5)])), ["Video", "Empty", "Texts", "Sound"])
    }

    func testANameByHandStays() throws {
        var p = T.project([T.clip("a", 60)], [T.shot(2, 0, 5), T.shot(3, 0, 5)], [T.sound("m", 1, 0, 30)])
        p.call(track: "V2", "  Dron ")
        XCTAssertEqual(names(p), ["Video", "Dron", "B-roll", "Music"])
        // other things on it change nothing
        p.overlays[0].kind = .text("T")
        XCTAssertEqual(names(p), ["Video", "Dron", "B-roll", "Music"])
        // the same name by hand: the other one gets a number nobody has
        p.call(track: "V2", "Video")
        XCTAssertEqual(names(p), ["Video", "Video", "B-roll", "Music"])
        var three = T.project([T.clip("a", 60)], [T.text(2, 0, 5), T.shot(3, 0, 5), T.shot(4, 0, 5)])
        three.call(track: "V2", "b-roll 2")
        XCTAssertEqual(names(three), ["Video", "b-roll 2", "B-roll", "B-roll 3", "Sound"])
        p.call(track: "V2", "B-roll")
        XCTAssertEqual(names(p), ["Video", "B-roll", "B-roll 2", "Music"])
        // it is saved with the project, and a switch leaves it alone
        p.flip(.locked, "V3")
        p.flip(.locked, "V3")
        let q = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(q.tracks?.names, ["V2": "B-roll"])
        p.call(track: "V2", "")
        XCTAssertNil(p.tracks)
        // the first tracks and the captions can have one too, a track that is gone has none
        p.call(track: "V1", "Rozhovor")
        p.call(track: "A1", "Song")
        p.call(track: "V3", "Pryč")
        p.overlays = []
        p.applySwitches()
        XCTAssertEqual(names(p), ["Rozhovor", "Song"])
        XCTAssertEqual(p.tracks?.names, ["V1": "Rozhovor", "A1": "Song"])
    }

    func testTidyTakesNamesAlong() {
        var p = T.project([T.clip("a", 60)], [T.text(2, 0, 5), T.shot(3, 10, 5), T.shot(3, 20, 5)], [T.sound("x", 1, 0, 5), T.sound("s", 2, 0, 5)])
        p.call(track: "V3", "Dron")
        p.call(track: "A1", "Ruchy")
        p.call(track: "V1", "Hlavní")
        XCTAssertEqual(names(p.tidied().project), ["Hlavní", "Dron", "Texts", "Voice", "Ruchy"])
    }

    /// A track between others with nothing on it can be hidden, locked and played alone like any other.
    func testSwitchesOfAnEmptyTrack() {
        var p = T.project([T.clip("a", 9)], [T.text(3, 0, 5)], [T.sound("m", 3, 0, 5)])
        for w in [Project.Switch.hidden, .silent, .locked] { p.flip(w, "V2"); XCTAssertTrue(p.isOn(w, "V2")); p.flip(w, "V2"); XCTAssertFalse(p.isOn(w, "V2")) }
        p.flip(.locked, "A2")
        XCTAssertTrue(p.isOn(.locked, "A2"))
        // alone it doesn't silence the others until something is on it
        p.flip(.alone, "A2")
        XCTAssertTrue(p.isOn(.alone, "A2"))
        XCTAssertFalse(p.audio[0].isOff)
        XCTAssertGreaterThan(p.clips[0].volume, 0)
        p.audio.append(T.sound("s", 2, 0, 5))
        p.applySwitches()
        XCTAssertEqual(p.audio.map(\.isOff), [true, false])
        XCTAssertEqual(p.clips[0].volume, 0)
        p.audio.removeLast()
        p.flip(.alone, "A2")
        // what comes there after that is hidden too, and gone tracks have no switches
        p.flip(.hidden, "V2")
        p.overlays.append(T.shot(2, 0, 5))
        p.normalizeOverlays()
        p.applySwitches()
        XCTAssertEqual(p.overlays.filter(\.isOff).count, 1)
        p.overlays = []
        p.audio = []
        p.applySwitches()
        XCTAssertNil(p.tracks)
    }

    // MARK: Heights and the line

    private func side(_ n: Int, _ common: Double? = nil, _ own: [Int: Double] = [:], sounds: Bool = false) -> Lanes.Side { .init(lanes: Array(1...n), common: common, own: own, rest: sounds ? Lanes.under : Lanes.over) }

    func testByThemselvesTheyFit() {
        let r = Lanes(top: 26, bottom: 286, pics: side(1), sounds: side(1, sounds: true))
        XCTAssertEqual([r.pic, r.sound], [64, 44])
        // as much room above V1 as for one more track
        XCTAssertGreaterThanOrEqual(r.line - 26 - Lanes.gap - 64, 64)
        // the second track comes and the line stays
        XCTAssertEqual(Lanes(top: 26, bottom: 286, pics: side(2), sounds: side(1, sounds: true), kept: r.line).line, max(r.line, 26 + side(2).needs(64)))
        // many of them get lower until all are seen
        for (n, m) in [(3, 2), (4, 3), (5, 3), (6, 4)] {
            for bottom in [286.0, 320, 400, 600] {
                var pics = side(n)
                pics.spare = 20
                let r = Lanes(top: 26, bottom: bottom, pics: pics, sounds: side(m, sounds: true)), room = bottom - 26
                guard pics.needs(Lanes.least) - 20 + side(m, sounds: true).needs(Lanes.least) <= room else { XCTAssertEqual([r.pic, r.sound], [18, 18]); continue }
                XCTAssertLessThanOrEqual(pics.needs(r.pic) - 20, r.line - 26, "\(n) \(m) \(bottom)")
                XCTAssertLessThanOrEqual(side(m, sounds: true).needs(r.sound), bottom - r.line, "\(n) \(m) \(bottom)")
                XCTAssertTrue(r.pic <= Lanes.pic && r.sound <= Lanes.sound && r.pic >= r.sound)
            }
        }
        // more than fits even as thin bands: each side has its half and scrolls
        let many = Lanes(top: 26, bottom: 286, pics: side(9), sounds: side(9, sounds: true))
        XCTAssertEqual([many.pic, many.sound], [18, 18])
        XCTAssertEqual(many.line, 26 + 143)
        // one side that needs little gives the rest to the other
        XCTAssertEqual(Lanes(top: 26, bottom: 286, pics: side(12), sounds: side(1, sounds: true)).line, 286 - side(1, sounds: true).needs(18))
    }

    func testEmptyTracksGetThinFirst() {
        var pics = side(4)
        pics.thin = [2, 3]
        let r = Lanes(top: 26, bottom: 286, pics: pics, sounds: side(1, sounds: true))
        XCTAssertLessThan(pics.high(2, r.pic), pics.high(1, r.pic))
        XCTAssertGreaterThan(r.pic, Lanes(top: 26, bottom: 286, pics: side(4), sounds: side(1, sounds: true)).pic)
        // with enough room they are as high as the others, and a height by hand counts for them too
        XCTAssertEqual(pics.high(2, 64), 64)
        pics.own = [2: 50]
        XCTAssertEqual(pics.high(2, 20), 50)
    }

    /// The video stays readable while the others are thin bands already, but a height set for all can make a band of it.
    func testTheVideoIsTheLastToGetThin() {
        var pics = side(4)
        (pics.main, pics.thin) = (1, [4])
        let r = Lanes(top: 26, bottom: 270, pics: pics, sounds: side(3, sounds: true))
        XCTAssertGreaterThanOrEqual(pics.high(1, r.pic), Lanes.mainLow)
        XCTAssertTrue(Lanes.hasJoins(pics.high(1, r.pic)))
        XCTAssertLessThan(pics.high(2, r.pic), pics.high(1, r.pic))
        XCTAssertLessThanOrEqual(pics.high(4, r.pic), pics.high(2, r.pic))
        // from the highest to the lowest without a jump
        var last = pics.high(1, Lanes.most)
        for h in stride(from: Lanes.most, through: Lanes.lowest, by: -1) {
            pics.common = h
            XCTAssertTrue((0...3).contains(last - pics.high(1, 0)), "\(h)")
            last = pics.high(1, 0)
        }
        XCTAssertEqual((1...4).map { pics.high($0, 0) }, [18, 18, 18, 18])
        XCTAssertEqual(Lanes.grown(20, ["V2": 128], by: 0.001, low: Lanes.lowest).common, 20 * 18 / 128, accuracy: 0.01)
        XCTAssertEqual(Lanes.grown(20, [:], by: 0.001, low: Lanes.lowest).common, Lanes.lowest)
    }

    /// The line moved by a hair changes the heights by a hair, wherever it is and however many tracks there are.
    func testNothingJumpsWithTheLine() {
        for (n, m, main) in [(1, 1, nil), (2, 1, 1), (3, 2, nil), (3, 2, 1), (5, 3, 1)] as [(Int, Int, Int?)] {
            var pics = side(n), sounds = side(m, sounds: true)
            (pics.spare, pics.main, sounds.usual) = (20, main, Lanes.sound)
            let own = Lanes(top: 0, bottom: 300, pics: pics, sounds: sounds)
            func at(_ y: Double) -> Lanes { Lanes(top: 0, bottom: 300, pics: pics, sounds: sounds, part: y / 300) }
            XCTAssertEqual([at(own.line).pic, at(own.line).sound], [own.pic, own.sound])
            for y in stride(from: 34.0, to: 264, by: 2) {
                let a = at(y), b = at(y + 2)
                XCTAssertTrue((0...3).contains(b.pic - a.pic) && (0...3).contains(a.sound - b.sound), "\(n) \(m) \(y): \(a) \(b)")
            }
        }
    }

    func testAllOfASideKeepsItsProportions() {
        // one is at the end already, the others go on, and back it is as it was
        let down = Lanes.grown(64, ["V2": 128], by: 0.2)
        XCTAssertEqual(down.common, 12.8, accuracy: 0.01)
        XCTAssertEqual(down.own["V2"]!, 25.6, accuracy: 0.01)
        let back = Lanes.grown(down.common, down.own, by: 5)
        XCTAssertEqual([back.common, back.own["V2"]!], [64, 128])
        // it ends when all of them are at the end
        XCTAssertEqual(Lanes.grown(64, ["V2": 128], by: 0.001).own["V2"], Lanes.least)
        XCTAssertEqual(Lanes.grown(64, [:], by: 0.001).common, Lanes.least)
        XCTAssertEqual(Lanes.grown(64, ["V2": 128], by: 100).common, Lanes.most)
        XCTAssertEqual(Lanes.grown(10, [:], by: 0.5).common, 10)
    }

    func testHeightsGoWithWhatIsOnTheTrack() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        func follow(_ own: [String: Double], _ was: [UUID: String], _ now: [UUID: String]) -> [String: Double] { Lanes.follow(own, was: was, now: now, tracks: Set(now.values).union(["V1", "A1"])) }
        let was = [a: "V1", b: "V2", c: "V3", d: "V3"]
        // nothing changed, one more thing, one less
        XCTAssertEqual(follow(["V3": 90], was, was), ["V3": 90])
        XCTAssertEqual(follow(["V3": 90], was, was.merging([UUID(): "V2"]) { a, _ in a }), ["V3": 90])
        XCTAssertEqual(follow(["V3": 90], was, [a: "V1", b: "V2", c: "V3"]), ["V3": 90])
        // the tracks change places
        XCTAssertEqual(follow(["V3": 90], was, [a: "V1", b: "V3", c: "V2", d: "V2"]), ["V2": 90])
        XCTAssertEqual(follow(["V2": 30, "V3": 90], was, [a: "V1", b: "V3", c: "V2", d: "V2"]), ["V2": 90, "V3": 30])
        // gone with everything on it, and never on what comes to its place
        XCTAssertEqual(follow(["V3": 90], was, [a: "V1", b: "V2"]), [:])
        XCTAssertEqual(follow(["V2": 90], was, [a: "V1", c: "V2", d: "V2"]), [:])
        // one thing put on another track changes neither of them
        XCTAssertEqual(follow(["V3": 90], was, [a: "V1", b: "V2", c: "V3", d: "V2"]), ["V3": 90])
        XCTAssertEqual(follow(["V2": 40], was, [a: "V1", b: "V2", c: "V3", d: "V2"]), ["V2": 40])
        // two tracks become one: the height comes along
        XCTAssertEqual(Lanes.follow(["V4": 70], was: [a: "V1", b: "V3", c: "V4"], now: [a: "V1", b: "V3", c: "V3"], tracks: ["V1", "V3"]), ["V3": 70])
        // another project: only what has no track goes
        XCTAssertEqual(follow(["V2": 40, "V7": 40], [:], was), ["V2": 40])
    }

    func testNoRoomAtAll() {
        for part in [nil, 0.0, 1] as [Double?] { for kept in [nil, 200.0] as [Double?] { for h in [nil, 200.0] as [Double?] {
            let r = Lanes(top: 26, bottom: 0, pics: side(3, h), sounds: side(2, sounds: true), part: part, kept: kept)
            XCTAssertTrue(r.line.isFinite && r.pic >= Lanes.least && r.sound >= Lanes.least)
        } } }
    }

    func testTheLineInTheHand() {
        func at(_ part: Double, _ a: Lanes.Side, _ b: Lanes.Side) -> Lanes { Lanes(top: 0, bottom: 300, pics: a, sounds: b, part: part) }
        // more room for one side makes its tracks higher and the others lower
        let mid = at(0.5, side(2), side(2, sounds: true)), low = at(0.8, side(2), side(2, sounds: true)), high = at(0.2, side(2), side(2, sounds: true))
        XCTAssertGreaterThan(low.pic, mid.pic)
        XCTAssertLessThan(low.sound, mid.sound)
        XCTAssertLessThan(high.pic, mid.pic)
        XCTAssertGreaterThan(high.sound, mid.sound)
        // they fill the side exactly, never less than a band with a name, never closed
        XCTAssertEqual(side(2).needs(mid.pic), 150, accuracy: 2)
        for p in stride(from: 0.0, through: 1, by: 0.05) {
            let r = at(p, side(3), side(4, sounds: true))
            XCTAssertTrue((Lanes.leastSide...300 - Lanes.leastSide).contains(r.line))
            XCTAssertTrue((Lanes.least...Lanes.fill).contains(r.pic) && (Lanes.least...Lanes.fill).contains(r.sound))
        }
        // heights somebody set hold
        let set = at(0.3, side(3, 90), side(2, 20, [2: 70], sounds: true))
        XCTAssertEqual([set.pic, set.sound], [90, 20])
        // one of its own changes nothing for the others, neither their height nor the line
        XCTAssertEqual(side(3, nil, [2: 30]).filling(200), side(3).filling(200))
        let was = Lanes(top: 0, bottom: 300, pics: side(2), sounds: side(1, sounds: true))
        for h in [18.0, 90, 220] {
            let r = Lanes(top: 0, bottom: 300, pics: side(2, nil, [2: h]), sounds: side(1, sounds: true), kept: was.line)
            XCTAssertEqual([r.line, r.pic, r.sound], [was.line, was.pic, was.sound])
        }
        XCTAssertEqual(Lanes(top: 0, bottom: 300, pics: side(2, 200), sounds: side(1, sounds: true), kept: was.line).line, was.line)
    }

    func testWhatFitsOnALowTrack() {
        XCTAssertEqual(Lanes.wave(64), 20)
        XCTAssertEqual(Lanes.wave(Lanes.least), 0)
        XCTAssertGreaterThan(Lanes.wave(200), Lanes.wave(100))
        XCTAssertTrue(Lanes.isLow(Lanes.least) && !Lanes.isLow(Lanes.sound))
        // under the name (to 20), then a transition, then the diamonds (from 18 over the bottom)
        for h in stride(from: Lanes.least, through: Lanes.most, by: 1) {
            if Lanes.hasKeys(h) { XCTAssertGreaterThanOrEqual(h - 18, 20) }
            if Lanes.hasJoins(h) { XCTAssertTrue(Lanes.join(h) >= 6 && 22 + Lanes.join(h) <= h - 16, "\(h)") }
            if Lanes.hasCurve(film: h) { XCTAssertGreaterThanOrEqual(h / 2, 20) }
        }
        XCTAssertTrue(Lanes.hasCurve(film: Lanes.pic - Lanes.wave(Lanes.pic)) && Lanes.hasJoins(Lanes.pic) && !Lanes.hasKeys(30))
    }
}
