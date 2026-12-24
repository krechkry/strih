import XCTest
@testable import Bombocut

/// Folders and names of the footage in the hands of a connected model: what it may do, what it leaves alone.
@MainActor final class OrganizingTests: XCTestCase {
    private var store: DocStore!
    override func setUp() async throws { store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString)) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: store.root) }

    private func doc() -> ProjectDoc {
        var d = ProjectDoc(Project(name: "Zkouška"))
        d.know([Listed(media: "v1.mov", title: "C0004", length: 9, sound: false, still: false), Listed(media: "v2.mov", title: "C0005", length: 9, sound: false, still: false),
                Listed(media: "s1.wav", title: "8c1f77aa03", length: 1, sound: true, still: false), Listed(media: "s2.wav", title: "mixkit-1490", length: 2, sound: true, still: false)])
        return d
    }
    private let me = Who.model("claude")

    func testEdits() throws {
        let d = doc()
        XCTAssertEqual(d.spoken.map(\.name), ["A1", "A2", "M1", "M2"])
        var o = Organizing(d, me: me, base: d.rev)
        try o.go([["do": "put", "src": ["M1", "M2"], "in": "Zvuky/Švihy"], ["do": "name", "names": ["M1": "Švih", "M2": "Klik"]], ["do": "put", "src": "A1", "in": "Den 1"],
                  ["do": "rename", "folder": "Den 1", "name": "Neděle"], ["do": "move", "folder": "Švihy", "in": ""], ["do": "remove", "folder": "Zvuky"], ["do": "make", "folder": "Neděle / Rozhovory"]])
        XCTAssertEqual(o.shelf.folders.map { o.shelf.path($0.id) }.sorted(), ["Neděle", "Neděle / Rozhovory", "Švihy"])
        XCTAssertEqual(o.shelf.path(o.shelf.place["s1.wav"]), "Švihy")
        XCTAssertEqual(o.shelf.names, ["s1.wav": "Švih", "s2.wav": "Klik"])
        XCTAssertTrue(o.shelf.mine.isEmpty && o.shelf.called.isEmpty && o.left.isEmpty)
        // a wrong one is said with its number
        XCTAssertThrowsError(try o.go([["do": "make", "folder": "X"], ["do": "put", "src": ["M9"], "in": "X"]])) { XCTAssertTrue(($0 as? EditError)?.text.contains("edit 2") == true) }
        XCTAssertThrowsError(try o.go([["do": "rename", "folder": "Není", "name": "X"]]))
        XCTAssertThrowsError(try o.go([["do": "move", "folder": "Neděle", "in": "Neděle/Rozhovory"]]))
        XCTAssertThrowsError(try o.go([["do": "fly"]]))
    }

    func testThePersonsHand() throws {
        var d = doc(), mine = UUID()
        d.arrange("Složka") { s in
            mine = s.make("Moje", id: mine)
            s.put(["s1.wav"], in: mine, hand: true)
            s.call("s2.wav", "Moje jméno", hand: true)
        }
        let edits: [[String: Any]] = [["do": "put", "src": ["M1", "M2"], "in": "Zvuky"], ["do": "name", "names": ["M1": "Švih", "M2": "Klik"]], ["do": "remove", "folder": "Moje"]]
        var o = Organizing(d, me: me, base: d.rev)
        try o.go(edits)
        XCTAssertEqual(o.shelf.place["s1.wav"], mine)
        XCTAssertEqual(o.shelf.path(o.shelf.place["s2.wav"]), "Zvuky")
        XCTAssertEqual(o.shelf.names, ["s1.wav": "Švih", "s2.wav": "Moje jméno"])
        XCTAssertEqual(o.left, ["M1 (placed by the person)", "M2 (named by the person)", "the folder Moje (it isn't yours)"])
        // the person asked for exactly that
        o = Organizing(d, me: me, base: d.rev)
        try o.go(edits.map { $0.merging(["asked": true]) { $1 } })
        XCTAssertTrue(o.left.isEmpty)
        XCTAssertEqual(o.shelf.folders.map(\.name), ["Zvuky"])
        // what they have changed since it looked is theirs even then
        o = Organizing(d, me: me, base: d.rev - 1)
        try o.go(edits.map { $0.merging(["asked": true]) { $1 } })
        XCTAssertEqual(o.shelf.place["s1.wav"], mine)
        XCTAssertEqual(o.left.count, 5)
    }

    func testOneJob() async throws {
        let d = doc(), a = Assistant(store: store, client: "claude")
        try store.add(d)
        try store.allow(d.project.id, "claude", Access())
        let id = d.project.id.uuidString
        let said = try await a.organize(["project": id, "job": "Úklid", "title": "Zvuky do složek", "edits": [["do": "put", "src": ["M1", "M2"], "in": "Zvuky"], ["do": "name", "names": ["M1": "Švih"]]]])
        XCTAssertTrue(said.contains("2 put into place, 1 named, 1 new folders"), said)
        XCTAssertTrue(said.contains("Zvuky/ 2"), said)
        _ = try await a.organize(["project": id, "job": "Úklid", "title": "Záběry", "edits": [["do": "put", "src": ["A1"], "in": "Den 1"]]])
        var now = try await store.copy(d.project.id)
        XCTAssertEqual(now.shelf.folders.count, 2)
        XCTAssertEqual(now.jobs.count, 1)
        XCTAssertTrue(DocText(doc: now).log(since: 0).contains("in the list of footage: M1, M2, folder Zvuky"), DocText(doc: now).log(since: 0))
        XCTAssertEqual(now.project, d.project.with(modified: now.project.modified))
        // all of the job is one step back
        _ = try now.undo()
        XCTAssertTrue(now.shelf.isEmpty)
        // a project where every edit waits for the person: it can only say what it would do
        try store.allow(d.project.id, "claude", Access(see: .text, trust: .ask))
        do { _ = try await a.organize(["project": id, "edits": [["do": "make", "folder": "X"]]]); XCTFail("it did it") } catch { XCTAssertTrue("\((error as? EditError)?.text ?? "")".contains("nothing was done")) }
    }
}
private extension Project { func with(modified: Date) -> Project { var p = self; p.modified = modified; return p } }
