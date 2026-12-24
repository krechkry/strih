import XCTest
@testable import Bombocut

/// Folders of the footage: what the panel shows, what each change does, one step back, and what stays on the disk.
@MainActor final class ShelfTests: XCTestCase {
    private var store: DocStore!
    private var made: [UUID] = []

    override func setUp() async throws {
        store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString))
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: store.root)
        for id in made { try? FileManager.default.removeItem(at: Paths.projects.appendingPathComponent(id.uuidString + ".json")) }
    }

    private func names(_ l: [Shelf.Line]) -> [String] {
        l.map { switch $0 { case .folder(let f, let d, let n, let open): String(repeating: " ", count: d) + f.name + " \(n)" + (open ? "" : " +"); case .file(let f, let d): String(repeating: " ", count: d) + f } }
    }

    func testLines() {
        var s = Shelf()
        let sounds = s.make("Zvuky"), hits = s.make("Údery", in: sounds), film = s.make("Film")
        s.put(["a", "b"], in: hits, hand: true)
        s.put(["c"], in: sounds, hand: true)
        s.put(["d"], in: film, hand: false)
        let all = ["e", "d", "c", "b", "a"]
        XCTAssertEqual(names(s.lines(all, closed: [])), ["Film 1", " d", "Zvuky 3", " Údery 2", "  b", "  a", " c", "e"])
        // a closed folder says how much is in it, whatever is deeper
        XCTAssertEqual(names(s.lines(all, closed: [sounds])), ["Film 1", " d", "Zvuky 3 +", "e"])
        // only a part is looked for: folders with nothing of it aren't there
        XCTAssertEqual(names(s.lines(["b"], closed: [], some: true)), ["Zvuky 1", " Údery 1", "  b"])
        XCTAssertEqual(names(s.lines(["b"], closed: [])), ["Film 0", "Zvuky 1", " Údery 1", "  b"])
        XCTAssertEqual(s.path(hits), "Zvuky / Údery")
        XCTAssertEqual(s.all(all, in: sounds), ["c", "b", "a"])
        XCTAssertEqual(names(Shelf().lines(all, closed: [])), all)
    }

    func testMovingAndRemoving() {
        var s = Shelf()
        let a = s.make("A"), b = s.make("B", in: a), c = s.make("C", in: b)
        s.put(["x"], in: b, hand: true)
        // never into itself or anything in it
        s.move(a, into: c)
        XCTAssertNil(s.folder(a)?.inside)
        XCTAssertFalse(s.fits(a, into: a))
        s.move(c, into: nil)
        XCTAssertEqual(s.path(c), "C")
        // what was in a folder goes one level up, not away
        s.move(c, into: b)
        s.remove(b)
        XCTAssertEqual(s.place["x"], a)
        XCTAssertEqual(s.path(c), "A / C")
        s.remove(a)
        XCTAssertNil(s.place["x"])
        XCTAssertTrue(s.mine.contains("x"))
        // two of the same name next to each other get a number
        let second = s.make("c ")
        XCTAssertEqual(s.folder(second)?.name, "c 2")
        s.rename(c, "   ")
        XCTAssertEqual(s.folder(c)?.name, "C")
        XCTAssertEqual(s.have("C"), c)
    }

    func testABrokenShelfStillShows() throws {
        var s = Shelf()
        let a = s.make("A"), b = s.make("B", in: a)
        s.folders[0].inside = b
        s.put(["x"], in: b, hand: true)
        s.place["y"] = UUID()
        let r = try JSONDecoder().decode(Shelf.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(r.lines(["x", "y"], closed: []).count, 4)
        XCTAssertEqual(try JSONDecoder().decode(Shelf.self, from: Data("{}".utf8)), Shelf())
    }

    func testOneStepBackAndAgain() throws {
        var d = EditTests.doc()
        d.know([Listed(media: "m.m4a", title: "hudba", length: 60, sound: true)])
        let before = d.project
        var id = UUID()
        XCTAssertTrue(d.arrange("složka") { id = $0.make("Zvuky"); $0.put(["m.m4a"], in: id, hand: true); $0.call("m.m4a", "Hudba, klidná", hand: false) })
        // the sound on the timeline is called the same
        XCTAssertEqual(d.project.audio[0].name, "Hudba, klidná")
        XCTAssertFalse(d.arrange("nic") { $0.put(["m.m4a"], in: id, hand: true) })
        // a change of the video in between leaves the folders alone when it goes back
        try d.change("nadpis") { $0.overlays = [] }
        try d.undo()
        XCTAssertEqual(d.shelf.place["m.m4a"], id)
        XCTAssertEqual(try d.undo(), "složka")
        XCTAssertEqual(d.shelf, Shelf())
        XCTAssertEqual(d.project.audio, before.audio)
        XCTAssertEqual(try d.redo(), "složka")
        XCTAssertEqual(d.shelf.names["m.m4a"], "Hudba, klidná")
        XCTAssertEqual(d.project.audio[0].name, "Hudba, klidná")
        XCTAssertEqual(try d.redo(), "nadpis")
        XCTAssertEqual(d.shelf.place["m.m4a"], id)
        XCTAssertTrue(d.project.overlays.isEmpty)
        // back to the name it came with
        d.arrange("jméno") { $0.call("m.m4a", nil, hand: true) }
        XCTAssertEqual(d.project.audio[0].name, "hudba")
    }

    /// A name the person gave the block on the timeline is theirs.
    func testANameOnTheTimelineStays() throws {
        var d = EditTests.doc()
        d.know([Listed(media: "m.m4a", title: "20 09 81 final", length: 60, sound: true)])
        d.arrange("jméno") { $0.call("m.m4a", "Švih", hand: false) }
        XCTAssertEqual(d.project.audio[0].name, "hudba")
    }

    func testAJobIsOneStep() throws {
        var d = EditTests.doc()
        let me = Who.model("claude")
        d.arrange("po ruce") { _ = $0.make("Moje") }
        let was = d.shelf, j = d.begin("roztřídit", by: me)
        try d.perform([.cut(media: "a.mov", from: 3, to: 5)], what: "střih", who: me, job: j)
        d.arrange("a", who: me, job: j) { _ = $0.make("Zvuky") }
        d.arrange("b", who: me, job: j) { $0.rename(was.folders[0].id, "Jeho") }
        let base = d.rev
        XCTAssertEqual(try d.undo(), "roztřídit")
        XCTAssertEqual(d.shelf, was)
        XCTAssertEqual(d.project.clips.count, 3)
        try d.redo()
        XCTAssertEqual(d.shelf.folders.map(\.name), ["Jeho", "Zvuky"])
        XCTAssertEqual(d.project.clips.count, 4)
        // what the person did since the model looked
        d.arrange("po ruce") { $0.put(["a.mov"], in: was.folders[0].id, hand: true) }
        XCTAssertNotNil(d.tidied(["a.mov"], since: base, but: me))
        XCTAssertNil(d.tidied(["b.mov"], since: d.rev, but: me))
    }

    /// The steps in the middle of a long job are dropped first, the folders from before it must not go with them.
    func testALongJobGoesBackToTheStart() throws {
        var d = EditTests.doc()
        let me = Who.model("claude"), j = d.begin("dlouhá", by: me)
        try d.perform([.cut(media: "a.mov", from: 3, to: 5)], what: "střih", who: me, job: j)
        for k in 0..<(ProjectDoc.undoLimit + 20) { d.arrange("složka", who: me, job: j) { _ = $0.make("\(k)") } }
        XCTAssertEqual(d.undoStack.count, ProjectDoc.undoLimit)
        try d.undo()
        XCTAssertEqual(d.shelf, Shelf())
        XCTAssertEqual(d.project.clips.count, 3)
    }

    func testItStaysOnTheDisk() async throws {
        let p = EditTests.doc().project
        made.append(p.id)
        try store.add(ProjectDoc(p))
        let folder = UUID(), other = DocStore(root: store.root)
        _ = try await store.session(p.id) { d in d.arrange("složka") { $0.make("Zvuky", id: folder); $0.put(["m.m4a"], in: folder, hand: true) } }
        _ = try await other.session(p.id) { d in try d.change("nadpis") { $0.overlays = [] } }
        var d = try await other.copy(p.id)
        XCTAssertEqual(d.shelf.folder(folder)?.name, "Zvuky")
        // looking at it writes nothing
        let state = store.root.appendingPathComponent(p.id.uuidString).appendingPathComponent("state.json"), when = try FileManager.default.attributesOfItem(atPath: state.path)[.modificationDate] as? Date
        _ = try await store.copy(p.id)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: state.path)[.modificationDate] as? Date, when)
        // back in another run of the app
        _ = try await other.session(p.id) { d in try d.undo() }
        _ = try await store.session(p.id) { d in try d.undo() }
        d = try await other.copy(p.id)
        XCTAssertEqual(d.shelf, Shelf())
        XCTAssertEqual(d.project.overlays.count, 1)
        _ = try await store.session(p.id) { d in try d.redo() }
        d = try await other.copy(p.id)
        XCTAssertEqual(d.shelf.place["m.m4a"], folder)
        // the project's own file knows nothing about it: the iPhone reads it as before
        let file = try String(contentsOf: Paths.projects.appendingPathComponent(p.id.uuidString + ".json"), encoding: .utf8)
        XCTAssertFalse(file.contains("Zvuky"))
    }

    /// Footage taken out of the project comes back with one step, to the same folder.
    func testTakenOut() throws {
        var d = EditTests.doc()
        d.arrange("Složka") { s in s.put(["a", "b"], in: s.make("Zvuky"), hand: true) }
        d.arrange("Vyřadit") { $0.gone.formUnion(["a"]) }
        XCTAssertEqual(d.shelf.gone, ["a"])
        XCTAssertEqual(try JSONDecoder().decode(Shelf.self, from: JSONEncoder().encode(d.shelf)), d.shelf)
        XCTAssertNotNil(d.shelf.place["a"])
        XCTAssertEqual(d.log.last?.tidied, ["a"])
        _ = try d.undo()
        XCTAssertTrue(d.shelf.gone.isEmpty)
    }

    /// Folders that sorting has emptied go, one with something in it stays with the way to it.
    func testEmptiedFolders() {
        var s = Shelf()
        let a = s.make("Kamera"), b = s.make("Karta", in: a), c = s.make("Zvuk", in: a), d = s.make("Fotky")
        s.put(["x"], in: b, hand: true)
        s.clear(a)
        XCTAssertEqual(Set(s.folders.map(\.id)), [a, b, d])
        s.put(["x"], in: d, hand: false)
        s.clear(a)
        XCTAssertEqual(s.folders.map(\.id), [d])
        XCTAssertNil(s.folder(c))
    }

    /// A state saved by build 2 has no folders in it.
    func testAnOlderProjectOpensTheSame() async throws {
        let p = EditTests.doc().project
        made.append(p.id)
        try store.add(ProjectDoc(p))
        _ = try await store.session(p.id) { d in try d.change("nadpis") { $0.overlays = [] } }
        let state = store.root.appendingPathComponent(p.id.uuidString).appendingPathComponent("state.json")
        var o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: state)) as? [String: Any])
        o["shelf"] = nil
        o["shelfRevs"] = nil
        try JSONSerialization.data(withJSONObject: o).write(to: state)
        let url = Paths.projects.appendingPathComponent(p.id.uuidString + ".json"), was = try Data(contentsOf: url)
        let d = try await store.copy(p.id)
        XCTAssertEqual(d.shelf, Shelf())
        XCTAssertEqual(d.undoStack.count, 1)
        XCTAssertEqual(try Data(contentsOf: url), was)
    }
}
