import XCTest
@testable import Bombocut

/// The parts of the video: they stay with their clips through every edit.
final class VideoPartsTests: XCTestCase {
    private func clip(_ f: String, _ a: Double, _ b: Double) -> Clip { var c = Clip(mediaFile: f, sourceDuration: 100); (c.inPoint, c.outPoint) = (a, b); return c }
    /// Six clips of ten seconds, the parts begin at 0, 20 and 40.
    private func video() -> Project {
        var p = Project(name: "x")
        p.clips = ["a", "b", "c", "d", "e", "f"].map { clip($0, 10, 20) }
        p.parts = [VideoPart(name: "Úvod", color: 0, start: 0), VideoPart(name: "Rozhovor", color: 1, start: 20), VideoPart(name: "Závěr", color: 2, start: 40)]
        return p
    }
    private func said(_ p: Project) -> String { p.partSpans.map { "\($0.part.name) " + String(format: "%g-%g", ($0.part.start * 1000).rounded() / 1000, ($0.end * 1000).rounded() / 1000) }.joined(separator: ", ") }

    func testTheyHoldToTheirClips() throws {
        let was = video(), c = was.clips.map(\.id)
        func after(_ e: EditCommand..., want: String, line: UInt = #line) throws {
            var p = was
            for x in e { try p.apply(x) }
            XCTAssertEqual(said(p), want, line: line)
        }
        try after(.trim(clip: c[0], side: .end, to: 15), want: "Úvod 0-15, Rozhovor 15-35, Závěr 35-55")
        // the start of the clip a part begins with is still where it begins, longer or shorter
        try after(.trim(clip: c[2], side: .start, to: 13), want: "Úvod 0-20, Rozhovor 20-37, Závěr 37-57")
        try after(.trim(clip: c[2], side: .start, to: 5), want: "Úvod 0-20, Rozhovor 20-45, Závěr 45-65")
        try after(.delete(clip: c[2]), want: "Úvod 0-20, Rozhovor 20-30, Závěr 30-50")
        try after(.delete(clip: c[2]), .delete(clip: c[3]), want: "Úvod 0-20, Závěr 20-40")
        try after(.delete(clip: c[0]), .delete(clip: c[1]), want: "Rozhovor 0-20, Závěr 20-40")
        try after(.speed(clip: c[1], to: 2), want: "Úvod 0-15, Rozhovor 15-35, Závěr 35-55")
        // one clip goes elsewhere, its part stays with the others
        try after(.move(clip: c[2], after: c[5]), want: "Úvod 0-20, Rozhovor 20-30, Závěr 30-60")
        try after(.move(clip: c[5], after: nil), want: "Úvod 0-30, Rozhovor 30-50, Závěr 50-60")
        // the new one belongs to what is before it
        try after(.insert(media: "g", from: 0, to: 5, length: 9, after: c[1], new: UUID(), like: nil), want: "Úvod 0-25, Rozhovor 25-45, Závěr 45-65")
        try after(.insert(media: "g", from: 0, to: 5, length: 9, after: nil, new: UUID(), like: nil), want: "Úvod 0-25, Rozhovor 25-45, Závěr 45-65")
        try after(.split(clip: c[2], at: 14, new: UUID()), .trim(clip: c[2], side: .end, to: 12), want: "Úvod 0-20, Rozhovor 20-38, Závěr 38-58")
        try after(.volume(clip: c[2], to: 0), want: "Úvod 0-20, Rozhovor 20-40, Závěr 40-60")
    }

    func testAPartOfOneClipGoesWithIt() throws {
        var p = video()
        p.parts![2].start = 30      // Rozhovor is only the third clip
        try p.apply(.move(clip: p.clips[2].id, after: p.clips[5].id))
        XCTAssertEqual(said(p), "Úvod 0-20, Závěr 20-50, Rozhovor 50-60")
    }

    func testInsideAClip() throws {
        var p = video()
        p.parts![1].start = 24      // the footage c at 14
        var q = p
        try q.apply(.trim(clip: p.clips[2].id, side: .start, to: 12))
        XCTAssertEqual(said(q), "Úvod 0-22, Rozhovor 22-38, Závěr 38-58")
        q = p
        try q.apply(.cut(media: "c", from: 13, to: 16))
        XCTAssertEqual(said(q), "Úvod 0-23, Rozhovor 23-37, Závěr 37-57")
        q = p
        try q.apply(.speed(clip: p.clips[2].id, to: 2))
        XCTAssertEqual(said(q), "Úvod 0-22, Rozhovor 22-35, Závěr 35-55")
        q = p
        try q.apply(.trim(clip: p.clips[2].id, side: .end, to: 13))
        XCTAssertEqual(said(q), "Úvod 0-23, Rozhovor 23-33, Závěr 33-53")
        // the part is only the end of that clip, and it is cut off
        p.parts![2].start = 30
        q = p
        try q.apply(.trim(clip: p.clips[2].id, side: .end, to: 13))
        XCTAssertEqual(said(q), "Úvod 0-23, Závěr 23-53")
    }

    /// Edits of the hand, what lies only on higher tracks, and the way back.
    func testTheHandAndTheWayBack() throws {
        let was = video()
        var d = ProjectDoc(was)
        try d.change("x", settled: true) { $0.clips.remove(at: 1) }
        XCTAssertEqual(said(d.project), "Úvod 0-10, Rozhovor 10-30, Závěr 30-50")
        try d.undo()
        XCTAssertEqual(d.project.parts, was.parts)
        _ = try d.redo()
        XCTAssertEqual(said(d.project), "Úvod 0-10, Rozhovor 10-30, Závěr 30-50")
        // the hand changes the parts themselves
        try d.change("x", settled: true) { $0.movePart(was.parts![1].id, to: 12) }
        XCTAssertEqual(said(d.project), "Úvod 0-12, Rozhovor 12-30, Závěr 30-50")
        // from the phone, which knows nothing of them
        var phone = d.project
        phone.clips.remove(at: 0)
        d.takeChanges(from: phone)
        XCTAssertEqual(said(d.project), "Úvod 0-2, Rozhovor 2-20, Závěr 20-40")
        // nothing on V1
        var up = Project(name: "x")
        up.overlays = [0, 1, 2].map { TidyTests.shot(2, Double($0) * 10, 10) }
        up.normalizeOverlays()
        up.holdEnd(30)
        up.parts = [VideoPart(name: "A", start: 0), VideoPart(name: "B", start: 10), VideoPart(name: "C", start: 20)]
        let id = up.overlays[2].id
        try up.edit(settled: true) { p in for k in p.overlays.indices where p.overlays[k].id == id { p.overlays[k].start = 24 }; p.holdEnd(34) }
        XCTAssertEqual(said(up), "A 0-10, B 10-24, C 24-34")
    }

    /// By the hand: as long as nothing behind an edge moves in time, the edge doesn't either.
    func testTheEdgeStaysWhenNothingMoves() throws {
        var was = video()
        was.audio = [AudioItem(file: "m", name: "m", sourceDuration: 200, start: 0, duration: 60)]
        let c = was.clips.map(\.id), plain = "Úvod 0-20, Rozhovor 20-40, Závěr 40-60"
        func after(_ body: @escaping (inout Project) throws -> Void, want: String, line: UInt = #line) throws {
            var p = was
            try p.edit(settled: true, body)
            XCTAssertEqual(said(p), want, line: line)
        }
        func new(_ d: Double) -> Clip { clip("new", 0, d) }
        // taken out with the place left empty, the only ones of a part, too
        for k in 0..<6 { try after({ $0.takeOut([c[k]], close: false) }, want: plain, line: #line) }
        try after({ $0.takeOut([c[2], c[3]], close: false) }, want: plain)
        try after({ $0.takeOut([c[4], c[5]], close: false) }, want: plain)
        try after({ $0.takeOut(18...26, close: false) }, want: plain)
        // up to a higher track
        try after({ $0.carry([c[2]], by: 0, up: 1) }, want: plain)
        try after({ $0.carry([c[4], c[5]], by: 0, up: 1) }, want: plain)
        // its start cut off
        try after({ $0.pull(c[2], leading: true, toLength: 7, close: false) }, want: plain)
        try after({ $0.pull(c[1], leading: false, toLength: 7, close: false) }, want: plain)
        // another shot over it, right there or across the edge
        try after({ $0.bring([new(4)], at: 20, lane: 1, insert: false) }, want: plain)
        try after({ $0.bring([new(4)], at: 18, lane: 1, insert: false) }, want: plain)
        // the empty place filled again
        var hole = was
        try hole.edit(settled: true) { $0.takeOut([c[2]], close: false) }
        try hole.edit(settled: true) { $0.bring([new(8)], at: 20, lane: 1, insert: false) }
        XCTAssertEqual(said(hole), plain)
        // the cut itself moved: the edge is on the cut
        try after({ $0.moveCut(c[1], c[2], by: 2) }, want: "Úvod 0-22, Rozhovor 22-40, Závěr 40-60")
        try after({ $0.moveCut(c[1], c[2], by: -2) }, want: "Úvod 0-18, Rozhovor 18-40, Závěr 40-60")
    }

    func testOneClipTakenElsewhere() throws {
        let was = video(), c = was.clips.map(\.id)
        func after(_ body: @escaping (inout Project) throws -> Void, want: String, line: UInt = #line) throws {
            var p = was
            try p.edit(settled: true, body)
            XCTAssertEqual(said(p), want, line: line)
        }
        // over the start of the video, its place stays empty
        try after({ $0.carry([c[2]], by: -20) }, want: "Úvod 0-20, Rozhovor 20-40, Závěr 40-60")
        // changed places with the last one of the part before: the one in the hand is the one that left
        try after({ $0.tuck([c[2]], before: c[1], on: 1, up: 0) }, want: "Úvod 0-30, Rozhovor 30-40, Závěr 40-60")
        try after({ $0.tuck([c[1]], before: c[3], on: 1, up: 0) }, want: "Úvod 0-10, Rozhovor 10-40, Závěr 40-60")
        try after({ $0.tuck([c[2]], before: c[0], on: 1, up: 0) }, want: "Úvod 0-30, Rozhovor 30-40, Závěr 40-60")
        // a whole part, between two others and into the middle of one
        try after({ $0.tuck([c[2], c[3]], before: c[0], on: 1, up: 0) }, want: "Rozhovor 0-20, Úvod 20-40, Závěr 40-60")
        try after({ $0.tuck([c[4], c[5]], before: c[3], on: 1, up: 0) }, want: "Úvod 0-20, Rozhovor 20-60")
        // everything from an edge on
        try after({ $0.carry(Set(c[2...]), by: 5) }, want: "Úvod 0-25, Rozhovor 25-45, Závěr 45-65")
        try after({ $0.carry([c[2]], by: -2) }, want: "Úvod 0-18, Rozhovor 18-40, Závěr 40-60")
        try after({ $0.carry([c[2]], by: 2) }, want: "Úvod 0-20, Rozhovor 20-40, Závěr 40-60")
    }

    /// What is put in at the place where a part begins opens that part. A copy of the clip before stays with it.
    func testPutInWhereAPartBegins() throws {
        let was = video()
        var p = was
        try p.edit(settled: true) { $0.bring([clip("new", 0, 5)], at: 20, lane: 1, insert: true) }
        XCTAssertEqual(said(p), "Úvod 0-20, Rozhovor 20-45, Závěr 45-65")
        p = was
        try p.edit(settled: true) { $0.bring([clip("b", 10, 15)], at: 20, lane: 1, insert: true) }
        XCTAssertEqual(said(p), "Úvod 0-25, Rozhovor 25-45, Závěr 45-65")
        p = was
        try p.edit(settled: true) { $0.bring([clip("new", 0, 5)], at: 10, lane: 1, insert: true) }
        XCTAssertEqual(said(p), "Úvod 0-25, Rozhovor 25-45, Závěr 45-65")
    }

    /// Any edits that leave the time as it is: the edges on the cuts never move.
    func testRandomHands() throws {
        for n in 0..<150 {
            var g = Dice(4100 + n)
            var p = Project(name: "x")
            p.clips = (0..<8).map { clip("m\($0)", g.within(0...20), g.within(24...50)) }
            p.audio = [AudioItem(file: "s", name: "s", sourceDuration: 900, start: 0, duration: p.duration)]
            let starts = p.clipStarts
            for k in [0, 2, 5] { p.addPart(at: starts[k]) { "P\($0)" } }
            let want = said(p)
            var did = ""
            for _ in 0..<8 {
                guard let x = p.placedClips.filter({ !$0.clip.isGap }).randomElement(using: &g) else { break }
                let id = x.clip.id, way = Int(g.within(0...3.99)), short = x.clip.duration * g.within(0.3...0.9)
                try p.edit(settled: true) { q in
                    switch way {
                    case 0: q.takeOut([id], close: false)
                    case 1: q.pull(id, leading: true, toLength: short, close: false)
                    case 2: q.pull(id, leading: false, toLength: short, close: false)
                    default: q.carry([id], by: 0, up: 1)
                    }
                }
                did += " \(way)@\(x.start)-\(x.end)>\(short)"
                XCTAssertEqual(said(p), want, "\(n)\(did)")
                if said(p) != want { break }
            }
        }
    }

    func testMakingAndChangingThem() {
        var p = video()
        p.parts = nil
        let id = p.addPart(at: 20) { "Část \($0)" }!
        XCTAssertEqual(said(p), "Část 1 0-20, Část 2 20-60")
        XCTAssertNil(p.addPart(at: 20.05) { "\($0)" }, "one begins there")
        XCTAssertNil(p.addPart(at: 60) { "\($0)" })
        p.addPart(at: 40) { "Část \($0)" }
        XCTAssertEqual(Set(p.parts!.map(\.color)).count, 3)
        p.movePart(id, to: 100)
        XCTAssertEqual(said(p), "Část 1 0-39.8, Část 2 39.8-40, Část 3 40-60")
        p.movePart(id, to: 25)
        p.editPart(id) { $0.name = "Rozhovor"; $0.color = 5; $0.start = 3 }
        XCTAssertEqual(said(p), "Část 1 0-25, Rozhovor 25-40, Část 3 40-60")
        p.removePart(p.parts![0].id)
        XCTAssertEqual(said(p), "Rozhovor 0-40, Část 3 40-60")
        p.removePart(p.parts![1].id)
        p.removePart(p.parts![0].id)
        XCTAssertNil(p.parts)
    }

    func testSavedAndReadAgain() throws {
        let p = video()
        XCTAssertEqual(try ProjectCoder.decode(Project.self, from: try ProjectCoder.encode(p)).parts, p.parts)
        // a project nobody made parts in says nothing about them
        var q = p
        q.parts = nil
        XCTAssertFalse(String(decoding: try ProjectCoder.encode(q), as: UTF8.self).contains("\"parts\""))
    }

    /// Whatever happens: in order, inside the video, none without a name, and the way back exact.
    func testRandomEdits() throws {
        for n in 0..<200 {
            var g = Dice(700 + n)
            var p = Project(name: "x")
            p.clips = (0..<Int(g.within(3...9))).map { k in g.chance(0.15) ? Clip.gap(g.within(1...4)) : clip("m\(k % 4)", g.within(0...20), g.within(24...50)) }
            for _ in 0..<5 { p.addPart(at: g.within(0...p.duration)) { "P\($0)" } }
            var d = ProjectDoc(p)
            for _ in 0..<12 {
                let was = d.project
                guard let c = was.clips.filter({ !$0.isGap }).randomElement(using: &g) else { break }
                let e: EditCommand = switch Int(g.within(0...5.99)) {
                case 0: .delete(clip: c.id)
                case 1: .move(clip: c.id, after: was.clips.filter { $0.id != c.id }.randomElement(using: &g)?.id)
                case 2: .trim(clip: c.id, side: g.chance(0.5) ? .start : .end, to: g.within(c.inPoint...c.outPoint))
                case 3: .speed(clip: c.id, to: g.within(0.5...3))
                case 4: .split(clip: c.id, at: g.within(c.inPoint...c.outPoint), new: UUID())
                default: .cut(media: c.mediaFile, from: c.inPoint + 1, to: c.inPoint + 3)
                }
                guard (try? d.perform([e], what: "x")) != nil else { continue }
                let all = d.project.parts ?? [], long = d.project.duration
                XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $0.start < $1.start }, "\(n) \(e)")
                XCTAssertTrue(all.allSatisfy { $0.start >= 0 && $0.start < long }, "\(n) \(e) \(all.map(\.start)) of \(long)")
                XCTAssertTrue(Set(all.map(\.id)).isSubset(of: (was.parts ?? []).map(\.id)), "\(n)")
                XCTAssertEqual(all.count, d.project.partSpans.count, "\(n)")
                if case .volume = e { XCTAssertEqual(all, was.parts) }
                try d.undo()
                XCTAssertEqual(d.project.parts, was.parts, "\(n) back from \(e)")
                _ = try d.redo()
            }
        }
    }
}

/// Parts read off the talk, written by a model and given to YouTube.
final class PartsGuessTests: XCTestCase {
    override func setUp() { Tongue.czech = true }
    override func tearDown() { Tongue.czech = AppLanguage.current == "cs" }

    /// Words one after another, two in a second.
    private func talk(_ a: Double, _ b: Double, _ who: Int? = nil) -> [PartsGuess.Said] { stride(from: a, to: b - 0.4, by: 0.5).map { .init(from: $0, to: $0 + 0.4, who: who) } }
    private func names(_ p: [PartsGuess.Part]?) -> String? { p.map { $0.map { "\($0.kind.name) \(Int($0.start.rounded()))" }.joined(separator: ", ") } }

    func testWhatIsPlain() {
        let cuts = [0.0, 5, 10, 30, 50, 55, 70, 90, 100, 110]
        // pictures, two people, pictures, one, pictures
        XCTAssertEqual(names(PartsGuess.find(talk(10.5, 30, 1) + talk(30, 49.5, 2) + talk(70.3, 99, 1), cuts: cuts, duration: 120)), "Úvod 0, Rozhovor 10, Ukázka 50, Povídání 70, Závěr 100")
        // the talk begins right away and is there to the end
        XCTAssertEqual(names(PartsGuess.find(talk(0.5, 49, 1) + talk(70.3, 119, 1), cuts: cuts, duration: 120)), "Povídání 0, Ukázka 50, Povídání 70")
    }

    func testNothingWhenItIsntSure() {
        let cuts = [0.0, 5, 10, 30, 50, 55, 70, 90, 100, 110]
        XCTAssertNil(PartsGuess.find(talk(0, 119), cuts: cuts, duration: 120), "one long talk")
        XCTAssertNil(PartsGuess.find([], cuts: cuts, duration: 120), "nobody talks")
        XCTAssertNil(PartsGuess.find(talk(10.5, 49.5) + talk(70.3, 99), cuts: [0], duration: 120), "one shot")
        XCTAssertNil(PartsGuess.find(talk(10.5, 49.5) + talk(75, 99), cuts: cuts, duration: 120), "it starts to talk in the middle of a shot")
        XCTAssertNil(PartsGuess.find(talk(10.5, 49.5) + talk(70.3, 73) + talk(90.1, 119), cuts: cuts, duration: 120), "a few words between pictures")
        XCTAssertNil(PartsGuess.find(talk(1, 5) + talk(12, 25), cuts: cuts, duration: 28), "too short")
    }

    func testFromAProject() {
        var p = Project(name: "x")
        func clip(_ f: String, _ d: Double) -> Clip { var c = Clip(mediaFile: f, sourceDuration: 100); (c.inPoint, c.outPoint) = (10, 10 + d); return c }
        p.clips = [clip("river", 12), clip("host", 30), clip("street", 15), clip("host", 30), clip("river", 13)]
        let words = stride(from: 0.0, to: 90, by: 0.5).map { Spoken.Word(text: "slovo", from: $0, to: $0 + 0.4) }
        func know(_ f: String) -> [Spoken.Word]? { f == "host" ? words : [] }
        guard case .parts(let g) = PartsGuess.of(p, words: know) else { return XCTFail("nothing found") }
        p.take(g, seed: UUID())
        XCTAssertEqual(p.parts!.map(\.name), ["Úvod", "Povídání", "Ukázka", "Povídání 2", "Závěr"])
        XCTAssertEqual(p.parts!.map(\.start), [0, 12, 42, 57, 87])
        XCTAssertEqual(PartsGuess.of(p, words: { $0 == "street" ? nil : know($0) }), .unheard)
        // muted, nobody hears it
        p.clips[1].volume = 0
        p.clips[3].volume = 0
        XCTAssertEqual(PartsGuess.of(p, words: know), .unsure)
    }

    @MainActor func testAModelMakesThem() async throws {
        var p = Project(name: "x")
        p.clips = [("a", 30.0), ("b", 40), ("c", 15)].map { f, d in var c = Clip(mediaFile: f, sourceDuration: 100); (c.inPoint, c.outPoint) = (10, 10 + d); return c }
        var d = ProjectDoc(p)
        let list: [[String: Any]] = [["do": "parts", "parts": [["name": "Úvod", "clip": "c1"], ["name": "Rozhovor", "clip": "c2", "at": 15, "color": "green"], ["name": "Závěr", "clip": "c3"]]]]
        try d.perform(try await EditInput.read(list, d, why: false).steps.map(\.command), what: "x")
        XCTAssertEqual(d.project.parts!.map(\.start), [0, 35, 70])
        XCTAssertEqual(d.project.parts!.map(\.colorName), ["blue", "green", "yellow"])
        XCTAssertTrue(DocText(doc: d).timeline(d.project).contains("parts of the video: \"Úvod\" 0.00-35.00 blue, \"Rozhovor\" 35.00-70.00 green, \"Závěr\" 70.00-85.00 yellow"), DocText(doc: d).timeline(d.project))
        XCTAssertEqual(Chapters(d.project)?.text, "0:00 Úvod\n0:35 Rozhovor\n1:10 Závěr")
        XCTAssertNil(Chapters(d.project)?.problem)
        let made = try Papers.save(d, ["chapters"], text: nil, to: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertEqual(try String(contentsOf: made[0], encoding: .utf8), "0:00 Úvod\n0:35 Rozhovor\n1:10 Závěr\n")
        do { _ = try await EditInput.read([["do": "parts", "parts": [["name": "A", "clip": "c1"], ["name": "B", "clip": "c1"]]]], d, why: false); XCTFail("two at one place") } catch {}
        try d.perform(try await EditInput.read([["do": "parts", "parts": [[String: Any]]()]], d, why: false).steps.map(\.command), what: "x")
        XCTAssertNil(d.project.parts)
        XCTAssertNil(Chapters(d.project))
    }

    func testWhatYouTubeWants() {
        var p = Project(name: "x")
        var c = Clip(mediaFile: "a", sourceDuration: 4000)
        c.outPoint = 4000
        p.clips = [c]
        p.parts = [VideoPart(name: "A", start: 12), VideoPart(name: "B", start: 100), VideoPart(name: "C", start: 3725)]
        XCTAssertEqual(Chapters(p)?.text, "0:00 Začátek\n0:12 A\n1:40 B\n1:02:05 C")
        p.parts = [VideoPart(name: "A", start: 3), VideoPart(name: "B", start: 100)]
        XCTAssertEqual(Chapters(p)?.text, "0:00 A\n1:40 B")
        XCTAssertEqual(Chapters(p)?.problem, .few)
        p.parts = [VideoPart(name: "A", start: 0), VideoPart(name: "B", start: 100), VideoPart(name: "C", start: 105)]
        XCTAssertEqual(Chapters(p)?.problem, .short("B"))
    }
}
