import XCTest
@testable import Bombocut

/// Numbers that look random and are the same in every run.
struct Dice: RandomNumberGenerator {
    var s: UInt64
    init(_ seed: Int) { s = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s &* 0x2545_F491_4F6C_DD1D }
    mutating func within(_ r: ClosedRange<Double>) -> Double { .random(in: r, using: &self) }
    mutating func chance(_ p: Double) -> Bool { within(0...1) < p }
    mutating func one<T>(_ a: [T]) -> T { a.randomElement(using: &self)! }
}

/// Kinds of things, and the tracks sorted by them.
final class TidyTests: XCTestCase {
    /// Things for the tests: a name, where it lies (a track, a time, a length) and what it is.
    static func layer(_ kind: OverlayKind, _ lane: Int, _ t: Double, _ d: Double) -> Overlay {
        var o = Overlay(kind: kind, start: t, duration: d)
        (o.lane, o.track) = (lane, 100 - lane)
        if !o.isText { o.aspect = 16.0 / 9 }
        return o
    }
    static func text(_ lane: Int, _ t: Double, _ d: Double, _ words: String = "T") -> Overlay { layer(.text(words), lane, t, d) }
    static func shot(_ lane: Int, _ t: Double, _ d: Double, _ file: String = "v.mov") -> Overlay { layer(.video(file: file, sourceDuration: 100, inPoint: 0), lane, t, d) }
    static func clip(_ file: String, _ d: Double) -> Clip { var c = Clip(mediaFile: file, sourceDuration: 100); c.outPoint = d; return c }
    static func sound(_ file: String, _ lane: Int, _ t: Double, _ d: Double, _ k: TrackKind? = nil) -> AudioItem {
        var a = AudioItem(file: file, name: file, sourceDuration: 200, start: t, duration: d)
        (a.lane, a.said) = (lane, k)
        return a
    }
    static func project(_ clips: [Clip], _ layers: [Overlay] = [], _ sounds: [AudioItem] = []) -> Project {
        var p = Project(name: "x")
        (p.clips, p.overlays, p.audio) = (clips, layers, sounds)
        p.normalizeOverlays()
        return p
    }
    /// "Video a b | B-roll v v", the tracks by their names from V1 up, then the sounds from A1 down.
    static func shape(_ p: Project) -> String {
        let s = p.sorts(), pic = p.picture, ear = p.soundLanes
        func what(_ q: Piece) -> String {
            switch q {
            case .clip(let c, _): return String(c.mediaFile.prefix(1))
            case .layer(let o):
                switch o.kind { case .text(let t): return t; case .adjustment: return "="; case .sticker: return "*"; case .image: return "i"; case .video(let f, _, _): return String(f.prefix(1)) }
            }
        }
        let up = (1...max(1, pic.top)).map { n in ([s.name(n)] + (pic.lanes[n] ?? []).map(what)).joined(separator: " ") }
        let down = Set(ear.values).sorted().map { n in ([s.name(n, sound: true)] + p.audio.filter { ear[$0.id] == n }.sorted { $0.start < $1.start }.map { String($0.file.prefix(1)) }).joined(separator: " ") }
        return (up + down).joined(separator: " | ")
    }
    private func shape(_ p: Project) -> String { Self.shape(p) }

    override func setUp() { Tongue.czech = false; TrackKind.heard = { ["s": .voice, "m": .music, "x": .sounds][$0.prefix(1)] } }
    override func tearDown() { Tongue.czech = AppLanguage.current == "cs"; TrackKind.heard = { _ in nil } }

    /// What has to be true about every project that was tidied.
    static func check(_ p: Project, _ q: Project, _ what: String, line: UInt = #line) {
        // nothing but the tracks is different
        func bare(_ p: Project) -> Project {
            var p = p
            for k in p.overlays.indices { (p.overlays[k].lane, p.overlays[k].track) = (nil, nil) }
            for k in p.audio.indices { p.audio[k].lane = nil }
            p.overlays.sort { $0.id.uuidString < $1.id.uuidString }
            p.tracks = nil
            return p
        }
        XCTAssertEqual(bare(p), bare(q), "\(what): only the tracks changed", line: line)
        // what is seen together lies in the same order
        let at = Dictionary(q.overlays.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }), was = p.overlayLanes, lane = q.overlayLanes
        for (n, b) in p.overlays.enumerated() {
            for a in p.overlays[..<n] where max(TimelineSnap.ticks(a.start), TimelineSnap.ticks(b.start)) < min(TimelineSnap.ticks(a.end), TimelineSnap.ticks(b.end)) {
                XCTAssertLessThan(at[a.id]!, at[b.id]!, "\(what): the order of what is seen together", line: line)
            }
        }
        // the switches hold for the same things
        func on(_ p: Project, _ s: Project.Switch) -> Set<UUID> {
            let lane = p.overlayLanes, ear = p.soundLanes
            return Set(p.clips.filter { _ in p.isOn(s, "V1") }.map(\.id) + p.overlays.filter { p.isOn(s, Project.name(lane[$0.id]!)) }.map(\.id) + p.audio.filter { p.isOn(s, Project.name(ear[$0.id]!, sound: true)) }.map(\.id))
        }
        for s in [Project.Switch.hidden, .silent, .alone, .locked] { XCTAssertEqual(on(p, s), on(q, s), "\(what): \(s)", line: line) }
        // a locked track has on it what it had
        for n in p.tracks?.locked ?? [] {
            let old = Set(n.hasPrefix("V") ? was.filter { Project.name($0.value) == n }.map(\.key) : p.soundLanes.filter { Project.name($0.value, sound: true) == n }.map(\.key))
            guard !old.isEmpty else { continue }
            let there = Set(n.hasPrefix("V") ? old.map { lane[$0]! } : old.map { q.soundLanes[$0]! })
            XCTAssertEqual(there.count, 1, "\(what): \(n) is locked", line: line)
            let new = Set(n.hasPrefix("V") ? lane.filter { there.contains($0.value) }.map(\.key) : q.soundLanes.filter { there.contains($0.value) }.map(\.key))
            XCTAssertEqual(old, new, "\(what): \(n) is locked", line: line)
        }
        // every track that isn't locked has one kind of things, and knows its number
        let s = q.sorts(), locked = Set(q.tracks?.locked ?? [])
        for n in Set(lane.values) where !locked.contains(Project.name(n)) && !(n == 1 && locked.contains("V1")) { XCTAssertNotNil(s.pictures[n], "\(what): V\(n) is mixed", line: line) }
        for n in Set(q.soundLanes.values) where !locked.contains(Project.name(n, sound: true)) { XCTAssertNotNil(s.sounds[n], "\(what): A\(n) is mixed", line: line) }
        XCTAssertTrue(q.overlays.allSatisfy { $0.lane == lane[$0.id] }, "\(what): every layer knows its track", line: line)
        // once more: nothing
        let again = q.tidied(mostNew: 99)
        if !again.did.isNothing || again.project != q { XCTFail("\(what): a second run did \(again.did), \(shape(q)) -> \(shape(again.project))", line: line) }
        var n = q
        n.normalizeOverlays()
        n.applySwitches()
        XCTAssertEqual(n, q, "\(what): it is settled", line: line)
    }

    private func tidy(_ p: Project, _ want: String?, line: UInt = #line) -> (project: Project, did: Tidied)? {
        let r = p.tidied()
        guard let want else {
            XCTAssertTrue(r.did.isNothing, shape(r.project), line: line)
            XCTAssertEqual(r.project, p, line: line)
            return nil
        }
        XCTAssertEqual(shape(r.project), want, line: line)
        Self.check(p, r.project, "", line: line)
        return r
    }

    func testKinds() {
        var logo = Self.layer(.image(file: "i.png"), 2, 0, 5), photo = Self.layer(.image(file: "i.png"), 2, 5, 5), gif = Self.shot(2, 10, 2)
        logo.transform.scale = 0.2
        photo.transform.scale = 1
        gif.loop = 0.5
        let p = Self.project([Self.clip("a", 20), .gap(20)], [logo, photo, gif, Self.text(2, 13, 1), Self.layer(.sticker("arrow", color: RGBA(r: 1, g: 1, b: 1, a: 1)), 2, 14, 1), Self.layer(.adjustment, 2, 15, 1),
                                                    Self.shot(2, 16, 2), Self.shot(2, 21, 5, "s"), Self.shot(2, 30, 5)],
                             [Self.sound("s", 1, 0, 3), Self.sound("m", 1, 3, 3), Self.sound("x", 1, 6, 30), Self.sound("?", 2, 0, 30), Self.sound("?", 2, 30, 3), Self.sound("voiceover-1.m4a", 2, 33, 40), Self.sound("a", 3, 0, 90), Self.sound("?", 3, 90, 3, .music)])
        let s = p.sorts()
        XCTAssertEqual(p.overlays.map { s.of[$0.id]! }, [.texts, .pictures, .texts, .texts, .texts, .changes, .pictures, .video, .pictures])
        XCTAssertEqual(p.audio.map { s.of[$0.id]! }, [.voice, .music, .sounds, .music, .sounds, .voice, .sounds, .music])
        XCTAssertNil(s.kind(2))
        XCTAssertEqual(s.name(2), "V2")
        XCTAssertEqual(s.name(1), "Video")
        XCTAssertEqual(s.name(1, sound: true), "A1")
    }

    func testTheMockup() {
        // like the picture Krystof saw: everything mixed
        let p = Self.project([Self.clip("a", 40)],
                             [Self.shot(2, 2, 4), Self.text(2, 8, 3, "T1"), Self.layer(.sticker("arrow", color: RGBA(r: 1, g: 1, b: 1, a: 1)), 2, 20, 2),
                              Self.text(3, 3, 2, "T2"), Self.shot(3, 12, 4), Self.shot(4, 24, 4), Self.text(4, 32, 3, "T3")],
                             [Self.sound("m", 1, 0, 20), Self.sound("s", 1, 22, 6), Self.sound("x", 2, 4, 1), Self.sound("s", 2, 8, 6), Self.sound("m", 2, 24, 16)])
        let r = tidy(p, "Video a | B-roll v v v | Texts and GIFs T2 T1 * T3 | Voice s s | Music m m | Sounds x")
        XCTAssertEqual(r?.did.was, 6)
        XCTAssertEqual(r?.did.now, 6)
        XCTAssertEqual(r?.did.more, [])
        XCTAssertEqual(r?.did.crossed, [])
    }

    func testNothingToDo() {
        _ = tidy(Self.project([Self.clip("a", 40)]), nil)
        _ = tidy(Self.project([Self.clip("a", 40)], [Self.shot(2, 2, 4), Self.text(3, 2, 4)], [Self.sound("s", 1, 0, 4), Self.sound("m", 2, 0, 40)]), nil)
        // two shots at once need two tracks, and that is how they lie
        _ = tidy(Self.project([Self.clip("a", 40)], [Self.shot(2, 2, 4), Self.shot(3, 3, 4), Self.shot(3, 10, 4)]), nil)
    }

    func testTheOrderStaysWhereTheyCoverEachOther() {
        // a shot over a title
        var r = tidy(Self.project([Self.clip("a", 40)], [Self.text(2, 2, 4), Self.shot(2, 10, 4), Self.shot(3, 3, 2), Self.text(3, 11, 2)]), "Video a | B-roll v | Texts and GIFs T T | B-roll 2 v")
        XCTAssertEqual(r?.did.crossed, [.init(top: .pictures, low: .texts)])
        XCTAssertEqual(r?.did.more, [.pictures])
        // an adjustment layer over one shot and under another
        r = tidy(Self.project([Self.clip("a", 40)], [Self.shot(2, 0, 10), Self.layer(.adjustment, 3, 0, 10), Self.shot(4, 0, 10), Self.text(2, 20, 5)]), "Video a | B-roll v | Adjustments = | B-roll 2 v | Texts and GIFs T")
        XCTAssertEqual(r?.did.crossed, [.init(top: .pictures, low: .changes)])
    }

    func testOneTrackForTexts() {
        _ = tidy(Self.project([Self.clip("a", 40)], [Self.text(2, 0, 4), Self.text(3, 4, 4), Self.text(4, 8, 4), Self.text(5, 20, 4)]), "Video a | Texts and GIFs T T T T")
        // rows stay whole when it costs nothing
        let p = Self.project([Self.clip("a", 40)], [Self.shot(2, 0, 4, "1"), Self.shot(2, 10, 4, "1"), Self.shot(3, 1, 2, "2"), Self.shot(3, 20, 4, "2"), Self.text(3, 30, 4)])
        _ = tidy(p, "Video a | B-roll 1 1 | B-roll 2 2 2 | Texts and GIFs T")
    }

    func testTitlesInEmptyPlacesOfTheFirstTrack() {
        let p = Self.project([Self.clip("a", 10), .gap(5), Self.clip("b", 10)], [Self.text(1, 10, 5), Self.shot(2, 0, 5)])
        XCTAssertEqual(p.overlayLanes[p.overlays[0].id], 1)
        _ = tidy(p, "Video a b | B-roll v | Texts and GIFs T")
    }

    func testEmptyTracksGo() {
        _ = tidy(Self.project([Self.clip("a", 40)], [Self.shot(2, 0, 4), Self.text(6, 0, 4)]), "Video a | B-roll v | Texts and GIFs T")
    }

    func testSwitches() {
        var p = Self.project([Self.clip("a", 40)], [Self.text(2, 0, 4, "T1"), Self.shot(2, 10, 4), Self.text(3, 6, 2, "T2"), Self.shot(3, 0, 4, "w"), Self.text(4, 20, 2, "T3")],
                             [Self.sound("m", 1, 0, 9), Self.sound("s", 1, 10, 9), Self.sound("m", 2, 10, 9), Self.sound("s", 2, 0, 9)])
        p.flip(.hidden, "V2")
        p.flip(.silent, "A1")
        p.flip(.locked, "V3")
        let r = tidy(p, "Video a | B-roll v | Texts and GIFs T3 | Texts and GIFs 2 T1 | V5 w T2 | Voice s | Voice 2 s | Music m | Music 2 m")
        XCTAssertEqual(r?.did.locked, ["V5"])
        XCTAssertEqual(r?.did.switched, [.texts, .voice, .music])
        // solo: everything else stays quiet
        p = Self.project([Self.clip("a", 40)], [Self.shot(2, 0, 4), Self.text(2, 5, 1)], [Self.sound("m", 1, 0, 9), Self.sound("s", 1, 10, 9)])
        p.flip(.alone, "A1")
        let q = tidy(p, "Video a | B-roll v | Texts and GIFs T | Voice s | Music m")?.project
        XCTAssertEqual(q?.tracks?.alone, ["A1", "A2"])
        XCTAssertEqual(q?.clips[0].volume, 0)
        XCTAssertEqual(q?.audio.filter(\.isOff).count, 0)
    }

    func testTwoPeopleKeepTheirTracks() {
        let p = Self.project([Self.clip("a", 40)], [], [Self.sound("s1", 1, 0, 4), Self.sound("s2", 2, 5, 4), Self.sound("s1", 1, 10, 4), Self.sound("s2", 2, 15, 4), Self.sound("m", 2, 20, 20)])
        _ = tidy(p, "Video a | Voice s s | Voice 2 s s | Music m")
    }

    /// Many projects nobody would cut: everything over everything. The rules hold for all of them.
    func testAnything() {
        for n in 0..<400 {
            var d = Dice(n + 1)
            let p = Self.anything(&d, layers: Int(d.within(0...26)), sounds: Int(d.within(0...12)), lanes: Int(d.within(1...8)))
            let r = p.tidied(mostNew: 99)
            guard !r.did.isNothing else { continue }
            Self.check(p, r.project, "project \(n) (\(shape(p)))")
        }
    }

    /// Anything over anything on `lanes` tracks.
    static func anything(_ d: inout Dice, layers: Int, sounds: Int, lanes: Int) -> Project {
        var clips: [Clip] = []
        for _ in 0..<Int(d.within(1...5)) { clips.append(d.chance(0.25) ? .gap(d.within(1...8)) : clip(d.one(["a", "b", "s"]), d.within(1...12))) }
        var over: [Overlay] = [], ends = Array(repeating: 0.0, count: lanes + 2)
        for _ in 0..<layers {
            let l = Int(d.within(2...Double(lanes + 1))), t = ends[l] + (d.chance(0.4) ? 0 : d.within(0...6)), long = d.within(0.3...6)
            ends[l] = t + long
            var o: Overlay
            switch Int(d.within(0...5.99)) {
            case 0, 1: o = text(l, t, long)
            case 2: o = layer(.adjustment, l, t, long)
            case 3: o = shot(l, t, long); o.loop = d.chance(0.3) ? 1 : nil
            case 4: o = layer(.image(file: "i.png"), l, t, long); o.transform.scale = d.within(0.2...1.2)
            default:
                var c = clip(d.one(["v", "s"]), long)
                if d.chance(0.5) { c.cut = CutTransition() }
                o = Overlay.of(c, at: t, canvas: 9.0 / 16)
                (o.lane, o.track) = (l, 100 - l)
            }
            if d.chance(0.05) { o.disabled = true }
            over.append(o)
        }
        var ear: [AudioItem] = [], heard = Array(repeating: 0.0, count: lanes + 2)
        for _ in 0..<sounds {
            let l = Int(d.within(1...Double(lanes + 1))), t = heard[l] + (d.chance(0.4) ? 0 : d.within(0...6)), long = d.within(0.3...20)
            heard[l] = t + long
            ear.append(sound(d.one(["s1", "s2", "m1", "m2", "x"]), l, t, long))
        }
        var p = project(clips, over.shuffled(using: &d), ear)
        p.holdEnd(max(p.duration, p.overlays.map(\.end).max() ?? 0))
        for _ in 0..<Int(d.within(0...3)) where d.chance(0.5) {
            p.flip(d.one([.hidden, .silent, .alone, .locked]), d.chance(0.5) ? Project.name(Int(d.within(1...Double(lanes + 1)))) : Project.name(Int(d.within(1...Double(lanes + 1))), sound: true))
        }
        return p
    }

    func testTwoHundredClips() {
        var d = Dice(7)
        let p = Self.anything(&d, layers: 200, sounds: 60, lanes: 6)
        let from = Date()
        let r = p.tidied(mostNew: 99)
        let took = Date().timeIntervalSince(from)
        print("TIDY 200 clips in \(took) s, \(r.did.was) -> \(r.did.now) tracks")
        XCTAssertLessThan(took, 1)
        Self.check(p, r.project, "200")
        // sorted it would need many more tracks: the layers stay, only the sounds are sorted
        let q = p.tidied()
        XCTAssertNotNil(q.did.tangled)
        XCTAssertEqual(q.project.overlays, p.overlays)
        XCTAssertNotEqual(q.project.audio, p.audio)
        let look = Date()
        for _ in 0..<100 { _ = p.sorts() }
        print("SORTS of 200 clips in \(Date().timeIntervalSince(look) * 10) ms")
    }
}
