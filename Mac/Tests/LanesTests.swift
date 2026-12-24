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
        // the same name by hand: the other one gets the number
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

    // MARK: Heights and the line

    private func side(_ n: Int, _ common: Double? = nil, _ own: [Int: Double] = [:], sounds: Bool = false) -> Lanes.Side { .init(lanes: Array(1...n), common: common, own: own, rest: sounds ? Lanes.under : Lanes.over) }

    func testByThemselvesTheyFit() {
        let r = Lanes(top: 26, bottom: 286, pics: side(1), sounds: side(1, sounds: true))
        XCTAssertEqual([r.pic, r.sound], [64, 44])
        // as much room above V1 as for one more track
        XCTAssertGreaterThanOrEqual(r.line - 26 - Lanes.gap - 64, 64)
        // the second track comes and the line stays
        XCTAssertEqual(Lanes(top: 26, bottom: 286, pics: side(2), sounds: side(1, sounds: true), kept: r.line).line, max(r.line, 26 + side(2).needs(64)))
        // many of them get lower, then each side has its half
        let many = Lanes(top: 26, bottom: 286, pics: side(6), sounds: side(6, sounds: true))
        XCTAssertEqual([many.pic, many.sound], [44, 34])
        XCTAssertEqual(many.line, 26 + 143)
        // three and two just fit when the room for a new one goes
        var pics = side(3)
        pics.spare = 20
        let five = Lanes(top: 26, bottom: 273, pics: pics, sounds: side(2, sounds: true))
        XCTAssertLessThanOrEqual(3 * (five.pic + Lanes.between) + Lanes.gap, five.line - 26)
        XCTAssertLessThanOrEqual(side(2, sounds: true).needs(five.sound), 273 - five.line)
        // one side that needs little gives the rest to the other
        XCTAssertEqual(Lanes(top: 26, bottom: 286, pics: side(6), sounds: side(1, sounds: true)).line, 286 - side(1, sounds: true).needs(34))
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
        XCTAssertTrue(Lanes.isLow(Lanes.least) && !Lanes.isLow(Lanes.lowSound) && Lanes.hasMarks(Lanes.lowPic) && !Lanes.hasMarks(30))
    }
}
