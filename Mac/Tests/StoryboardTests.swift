import PDFKit
import XCTest
@testable import Bombocut

/// Footage at a glance: where the picture changes, what is measured about a voice, and what a model gets to see.
@MainActor
final class StoryboardTests: XCTestCase {
    private var store: DocStore!

    override func setUp() async throws {
        store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString))
        for u in Folders.children(of: Paths.projects) { try? FileManager.default.removeItem(at: u) }
        Footage.hears = { true }
        Footage.ears = { _, _, _ in [Spoken.Word(text: "Dobrý", from: 0.3, to: 0.6), Spoken.Word(text: "den.", from: 0.65, to: 0.9), Spoken.Word(text: "Konec.", from: 2.6, to: 3.0)] }
    }

    override func tearDown() async throws {
        Footage.hears = { Footage.transcribes && SpeechModels.complete(.parakeet) }
        Footage.ears = { try await Listening.words($0, length: $1, language: $2) }
    }

    func testWhereThePictureChanges() {
        // a cut at 3 s, then a slow way to another place
        let place = [0, 0.1, 0, 0.1, 0, 0.1, 5, 5.1, 5.3, 5.5, 5.7, 5.9, 6.1]
        let cuts = Storyboard.cuts(place.indices.map { Double($0) * 0.5 }, length: 6.5) { a, b in abs(place[a] - place[b]) }
        XCTAssertEqual(cuts.map(\.at), [0, 2.75, 5.25])
        XCTAssertEqual(Storyboard.cuts([], length: 3) { _, _ in 0 }.count, 1)

        var f = FootageFile(key: "k", name: "C0001.MP4", length: 60)
        f.moments = (0..<240).map { FootageFile.Moment(at: Double($0) * 0.25, light: 0.5, sharp: $0 == 72 ? 9 : 5, shake: 0.1, pan: 0, move: 0.1) }
        f.words = [.init(text: "a", from: 0, to: 7.4), .init(text: "b", from: 8.6, to: 60)]
        // someone talks for a minute without a change: cut where they pause, a flash of 0.3 s is no part
        let cells = Storyboard.cells([(0, 1), (30, 0.9), (30.3, 0.9)], f)
        XCTAssertEqual(cells.first?.from, 0)
        XCTAssertEqual(cells.last?.to, 60)
        XCTAssertEqual(cells[0].to, 8, accuracy: 0.01)
        for (a, b) in zip(cells, cells.dropFirst()) { XCTAssertEqual(a.to, b.from) }
        XCTAssertTrue(cells.allSatisfy { $0.at >= $0.from && $0.at <= $0.to && $0.to - $0.from <= 10.1 })
        XCTAssertTrue(cells.contains { $0.at == 18 }, "the sharpest frame of its part")

        // more files share the room there is, what is alike becomes one first, no file is left out
        let few = PictureBoard.fewer([cells, [.init(from: 0, to: 2, at: 1, change: 1), .init(from: 2, to: 5, at: 4, change: 1.2)], []], 5)
        XCTAssertEqual(few.map(\.count), [3, 2, 0])
        XCTAssertEqual(few[0].last?.to, 60)
        XCTAssertEqual(PictureBoard.fewer([cells, cells], 1).map(\.count), [1, 1])
    }

    func testWhatIsMeasuredAboutAVoice() {
        var words: [Spoken.Word] = [], levels = [Float](repeating: -60, count: 4000), t = 0.0
        func say(_ n: Int, each: Double, loud: Float) {
            for k in 0..<n {
                let w = Spoken.Word(text: k == n - 1 ? "mluva." : "mluva", from: t, to: t + each * 0.9)
                for i in Int(w.from * 100)..<Int(w.to * 100) { levels[i] = loud }
                words.append(w)
                t += each
            }
        }
        for _ in 0..<4 { say(6, each: 0.4, loud: -30); t += 0.4 }
        let shout = t
        say(6, each: 0.4, loud: -20)
        t += 2.5
        let quick = t
        say(6, each: 0.25, loud: -30)
        let signs = Sign.of(words, levels: levels, sounds: [.init(name: "laughter", from: 1, to: 2, sure: 0.9), .init(name: "dog", from: 3, to: 4, sure: 0.42)])
        XCTAssertEqual(signs.map(\.kind), [.sound, .louder, .pause, .faster])
        XCTAssertEqual(signs[1].from, shout, accuracy: 0.01)
        XCTAssertEqual(signs[1].by, 10, accuracy: 0.5)
        XCTAssertEqual(signs[2].by, 2.54, accuracy: 0.05)
        XCTAssertEqual(signs[3].from, quick, accuracy: 0.01)
        XCTAssertEqual(signs[0].text, "laughter")
        // two sentences are too few to say what is usual
        XCTAssertTrue(Sign.of(Array(words.prefix(12)), levels: levels, sounds: []).isEmpty)
        XCTAssertEqual(["příjemný", "krk", "42", "Ahoj"].map(Sign.syllables), [3, 1, 4, 2])
        XCTAssertEqual(Overview.short("krátký text", 60), "krátký text")
        XCTAssertLessThan(Overview.short(String(repeating: "slovo ", count: 100), 60).count, 70)
    }

    func testAModelSeesAProjectAtOnce() async throws {
        let files = [try await ReadyTests.talk("Hello, this is the first one."), try await ReadyTests.talk("And the second one is here, a little longer.")]
        var d = ProjectDoc(Project(name: "Přehled"))
        d.know(files.enumerated().map { Listed(media: $1, title: "C000\($0 + 1)", length: 4) })
        d.results = FileManager.default.temporaryDirectory.appendingPathComponent("prehled-" + UUID().uuidString).path
        try store.add(d)
        let model = Assistant(store: store, client: "tester"), id = d.project.id.uuidString

        guard case .image(let all, let mime, let text) = try await model.storyboard(["project": id]) else { return XCTFail("no picture") }
        XCTAssertEqual(mime, "image/jpeg")
        XCTAssertLessThan(all.count, 700_000)
        let i = try XCTUnwrap(NSBitmapImageRep(data: all))
        XCTAssertLessThanOrEqual(max(i.pixelsWide, i.pixelsHigh), 1568)
        XCTAssertTrue(text.contains("A1 C0001") && text.contains("A2 C0002") && text.contains("\"Dobrý den.") && text.contains("w1-"), text)

        // from near, and the second time from what was kept
        guard case .image(_, _, let near) = try await model.storyboard(["project": id, "src": ["A1"], "from": 0, "to": 2]) else { return XCTFail("no picture") }
        XCTAssertEqual(near.components(separatedBy: "\n").count, 5, near)
        XCTAssertTrue(near.contains("  0.50-1.00 picture 0.75 | ") && near.contains("w2 \"den.\""), near)
        let start = Date()
        _ = try await model.storyboard(["project": id])
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)

        // the file for somebody without the app
        guard case .text(let path) = try await model.storyboard(["project": id, "save": true]) else { return XCTFail("no file") }
        let pdf = try XCTUnwrap(PDFDocument(url: URL(fileURLWithPath: path)))
        XCTAssertTrue(pdf.string?.contains("C0002") == true && pdf.string?.contains("den.") == true, pdf.string ?? "")
        guard case .text(let again) = try await model.storyboard(["project": id, "save": true]) else { return XCTFail("no file") }
        XCTAssertNotEqual(path, again, "never over another file")

        // who may only read gets the text alone, and no file with pictures
        try store.allow(d.project.id, "tester", Access(see: .text, trust: .direct))
        guard case .text(let only) = try await model.storyboard(["project": id]) else { return XCTFail("a picture went out") }
        XCTAssertTrue(only.contains("\"Dobrý den."))
        do { _ = try await model.storyboard(["project": id, "save": true]); XCTFail("a file with pictures went out") } catch {}
        do { _ = try await model.storyboard(["project": id, "timeline": true]); XCTFail("nothing is on the timeline") } catch {}
    }
}
