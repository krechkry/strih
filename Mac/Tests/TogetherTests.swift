import XCTest
@testable import Bombocut

/// The person in the window and a model at the same project: steps forward, what is in hand, what a model is doing, and
/// that nothing a newer app wrote gets lost here.
@MainActor
final class TogetherTests: XCTestCase {
    private var store: DocStore!

    override func setUp() async throws {
        store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString))
        for u in Folders.children(of: Paths.projects) { try? FileManager.default.removeItem(at: u) }
    }

    private func same(_ a: Project, _ b: Project, _ line: UInt = #line) {
        var a = a
        a.modified = b.modified
        XCTAssertEqual(a, b, line: line)
    }

    // MARK: Forward

    func testStepsForward() throws {
        var d = EditTests.doc()
        let ids = d.project.clips.map(\.id), was = d.project
        XCTAssertNil(d.redoWhat)
        XCTAssertThrowsError(try d.redo())
        try d.perform([.volume(clip: ids[0], to: 0.5)], what: "první")
        try d.perform([.cut(media: "a.mov", from: 3, to: 5)], what: "druhá")
        let done = d.project
        XCTAssertEqual(d.undoWhat, "druhá")
        try d.undo()
        try d.undo()
        same(d.project, was)
        XCTAssertNil(d.undoWhat)
        XCTAssertEqual(d.redoWhat, "první")
        XCTAssertEqual(try d.redo(), "první")
        XCTAssertEqual(try d.redo(), "druhá")
        same(d.project, done)
        XCTAssertNil(d.redoWhat)
        // and back again, as many times as one likes
        XCTAssertEqual(try d.undo(), "druhá")
        XCTAssertEqual(d.project.clips[0].volume, 0.5)
        // a new change closes the way forward
        try d.perform([.volume(clip: ids[1], to: 0.2)], what: "jinam")
        XCTAssertNil(d.redoWhat)
        XCTAssertThrowsError(try d.redo())
        XCTAssertEqual(d.log.map(\.rev), Array(2...(d.log.count + 1)))
    }

    /// A model's job goes back and forward as one step, and done again it is the person's, so the model can't take it back.
    func testAJobForward() throws {
        var d = EditTests.doc()
        let m = Who.model("m"), ids = d.project.clips.map(\.id), j = d.begin("sestřih", by: m)
        for k in 0..<3 { try d.perform([.volume(clip: ids[k], to: 0.1 * Double(k + 1))], what: "krok \(k)", who: m, job: j) }
        let done = d.project
        XCTAssertEqual(d.undoWhat, "sestřih")
        try d.undo()
        XCTAssertEqual(try d.redo(), "sestřih")
        same(d.project, done)
        XCTAssertThrowsError(try d.undo(who: m))
        XCTAssertEqual(try d.undo(), "sestřih")
        XCTAssertEqual(d.project.clips.map(\.volume), [1, 1, 1])
    }

    func testLocksAndProposalsForward() throws {
        var d = EditTests.doc()
        let p = try d.propose("t", base: 1, [("a", .cut(media: "a.mov", from: 3, to: 5))], by: .model("m"))
        try d.accept(p.id)
        try d.undo()
        XCTAssertEqual(try d.proposal(p.id).edits[0].state, .returned)
        var locked = d
        try locked.lock("a.mov", 2, 6, why: "vtip")
        XCTAssertThrowsError(try locked.redo()) { XCTAssertTrue("\($0)".contains("vtip"), "\($0)") }
        try d.redo()
        XCTAssertEqual(try d.proposal(p.id).edits[0].state, .accepted)
        try d.undo()
        XCTAssertEqual(try d.proposal(p.id).edits[0].state, .returned)
    }

    /// Both ways survive closing, and a missing step ends the way instead of jumping over it.
    func testBothWaysComeBackFromDisk() async throws {
        let made = EditTests.doc(), id = made.project.id, ids = made.project.clips.map(\.id), dir = store.root.appendingPathComponent(id.uuidString)
        try store.add(made)
        try await store.session(id) { d in for k in 0..<3 { try d.perform([.volume(clip: ids[k], to: 0.5)], what: "\(k)") } }
        try await store.session(id) { d in
            try d.undo()
            try d.undo()
        }
        XCTAssertEqual(Folders.children(of: dir.appendingPathComponent("redo")).count, 2)
        let other = DocStore(root: store.root)
        try await other.session(id) { d in
            XCTAssertEqual(d.redoWhat, "1")
            try d.redo()
            try d.redo()
            XCTAssertEqual(d.project.clips.map(\.volume), [0.5, 0.5, 0.5])
        }
        XCTAssertEqual(Folders.children(of: dir.appendingPathComponent("redo")).count, 0)
        // a step that is there but can't be read says so and changes nothing
        let last = try await store.session(id) { $0.undoStack.last!.rev }
        try Data("x".utf8).write(to: dir.appendingPathComponent("undo/\(last).json"))
        do { try await store.session(id) { try $0.undo() }; XCTFail("jumped") } catch { XCTAssertEqual((error as? EditError)?.text.contains("can't be read"), true) }
        try FileManager.default.removeItem(at: dir.appendingPathComponent("undo/\(last).json"))
        try await store.session(id) { d in
            XCTAssertEqual(d.undoStack.count, 0)
            XCTAssertEqual(d.project.clips.map(\.volume), [0.5, 0.5, 0.5])
        }
    }

    // MARK: A newer app

    private func write(_ change: (inout [String: Any]) -> Void) throws -> (UUID, URL) {
        let p = EditTests.doc().project, url = Paths.projects.appendingPathComponent(p.id.uuidString + ".json")
        var d = try JSONSerialization.jsonObject(with: ProjectCoder.encode(p)) as! [String: Any]
        change(&d)
        try JSONSerialization.data(withJSONObject: d).write(to: url)
        return (p.id, url)
    }

    func testWhatANewerAppWroteStays() async throws {
        let (id, url) = try write { d in
            d["future"] = "nové"
            var clips = d["clips"] as! [[String: Any]]
            clips[0]["sparkle"] = 7
            d["clips"] = clips
        }
        func look() throws -> (String?, Int?) {
            let d = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
            return (d["future"] as? String, (d["clips"] as! [[String: Any]])[0]["sparkle"] as? Int)
        }
        try await store.session(id) { d in try d.perform([.volume(clip: d.project.clips[0].id, to: 0.5)], what: "x") }
        XCTAssertEqual(try look().0, "nové")
        XCTAssertEqual(try look().1, 7)
        try await store.session(id) { d in try d.undo() }
        try await store.session(id) { d in try d.redo() }
        XCTAssertEqual(try look().0, "nové")
        XCTAssertEqual(try look().1, 7)
    }

    func testAProjectForANewerAppIsOnlyLookedAt() async throws {
        let (id, url) = try write { $0["needs"] = ["hologram"] }
        let was = try Data(contentsOf: url)
        let clips = try await store.session(id) { $0.project.clips.count }
        XCTAssertEqual(clips, 3)
        do { try await store.session(id) { d in try d.perform([.volume(clip: d.project.clips[0].id, to: 0.5)], what: "x") }; XCTFail("written") } catch { XCTAssertEqual((error as? EditError)?.text.contains("newer version"), true, "\(error)") }
        XCTAssertEqual(try Data(contentsOf: url), was)
    }

    // MARK: Hand in hand

    func testWhatThePersonHasInHand() async throws {
        let made = EditTests.doc(), id = made.project.id
        try store.add(made)
        XCTAssertNil(InHand.now(id, store))
        var h = InHand(project: id, playhead: 12.345, selected: [made.project.clips[1].id, UUID()], range: [3, 5])
        try h.write(store)
        let out = try await BombocutTool.run(["look", String(id.uuidString.prefix(8))], store: store, person: false)
        XCTAssertTrue(out.hasPrefix("The person has this project open, playhead at 12.35 s, marked 3.00-5.00 s, selected: c2\n"), out)
        XCTAssertNil(InHand.now(UUID(), store))
        // the window is gone (no program has this number)
        h.pid = 99_999_999
        try h.write(store)
        XCTAssertNil(InHand.now(id, store))
    }

    func testWhatAModelIsDoing() async throws {
        let made = EditTests.doc(), id = made.project.id, store = store!
        try store.add(made)
        try await Activity.during(Activity(who: "claude", project: id, tool: "export"), store) { at in
            let now = Activity.all(store)
            XCTAssertEqual(now.map(\.tool), ["export"])
            XCTAssertTrue(now[0].isRunning)
            try await Task.sleep(for: .milliseconds(450))
            at(0.5, "video")
            XCTAssertEqual(Activity.all(store)[0].done, 0.5)
            XCTAssertEqual(Activity.all(store)[0].note, "video")
        }
        XCTAssertFalse(Activity.all(store)[0].isRunning)
        // one file for a model and project, also when the work fails; the person's own commands aren't there
        do { _ = try await BombocutTool.run(["edit", String(id.uuidString.prefix(8)), #"{"do":"delete","clip":"c99"}"#, "--job", "Úklid"], store: store, person: false); XCTFail() } catch {}
        XCTAssertEqual(Activity.all(store).map(\.what), ["Úklid"])
        XCTAssertNotNil(Activity.all(store)[0].ended)
        _ = try await BombocutTool.run(["look", String(id.uuidString.prefix(8))], store: store, person: true)
        XCTAssertEqual(Activity.all(store).map(\.tool), ["edit"])
    }
}
