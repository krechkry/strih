import PDFKit
import XCTest
@testable import Bombocut

/// Footage at a glance: where the picture changes, what is measured about a voice, and what a model gets to see.
@MainActor
final class StoryboardTests: XCTestCase {
    /// All tries at a sentence together, also given up ones and heard a little differently, and nothing that only sounds alike.
    func testTheSameSentenceSaidAgain() {
        func spoken(_ t: String, _ start: Double = 0) -> [Spoken.Word] {
            var at = start
            return t.components(separatedBy: " ").compactMap { w in
                guard w != "|" else { at += 2; return nil }
                defer { at += 0.4 }
                return Spoken.Word(text: w, from: at, to: at + 0.3)
            }
        }
        let a = spoken("Dneska vám ukážu tři nové efekty. | Ehm dneska vám ukážu | Dneska vám ukážeme tři nové efekty. Začneme tím prvním, který je nejlepší. | A pak uvidíme.")
        let b = spoken("Dneska vám ukážu tři nové efekty. Začneme tím prvním, který je nejlepší. | To je dneska všechno, mějte se hezky.")
        let g = Takes.find([a, b])
        func said(_ t: Takes.Take) -> String { [a, b][t.file][t.words].map(\.text).joined(separator: " ") }
        XCTAssertEqual(g.count, 2, "\(g.map { $0.map(said) })")
        XCTAssertEqual(g[0].map(said), ["Dneska vám ukážu tři nové efekty.", "Ehm dneska vám ukážu", "Dneska vám ukážeme tři nové efekty.", "Dneska vám ukážu tři nové efekty."])
        XCTAssertEqual(g[0].map(\.part), [1, 0.5, 1, 1])
        XCTAssertEqual(g[1].map(said), ["Začneme tím prvním, který je nejlepší.", "Začneme tím prvním, který je nejlepší."])
        // two sentences always said together are one take
        let c = Takes.find([b, b])
        XCTAssertEqual(c.map(\.count), [2, 2])
        XCTAssertEqual(c[0][0].words, 0..<12)
        XCTAssertTrue(Takes.find([spoken("Já si myslím, že to je dobře. | A já si myslím, že ne. | Co si o tom myslíš ty? | Nic není lepší než dobrá káva ráno.")]).isEmpty)
        XCTAssertTrue(Takes.find([[], []]).isEmpty)

        // two hours of talking don't take long
        let some = ["město", "řeka", "kamera", "světlo", "práce", "škola", "večer", "hudba", "kuchyně", "zahrada", "cesta", "obraz", "přítel", "jídlo", "víno", "tráva", "strom", "okno", "dveře", "stůl"]
        var seed: UInt64 = 7
        func random() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % some.count }
        let long = spoken((0..<1600).map { _ in (0..<9).map { _ in some[random()] }.joined(separator: " ") + "." }.joined(separator: " "))
        let start = Date()
        _ = Takes.find([long])
        XCTAssertLessThan(Date().timeIntervalSince(start), 12)
        print("takes of \(long.count) words: \(Date().timeIntervalSince(start)) s")
    }

    /// A file whose disk is away, or a broken one, doesn't take the others with it.
    /// Files in the window's folder have a code for a name, the overview calls them as the person knows them.
    func testFootageIsCalledAsInTheWindow() {
        var d = ProjectDoc(Project(name: "Jména"))
        d.know([Listed(media: "9F1C.mov", title: "rozhovor", length: 5), Listed(media: "77AB.mov", title: "IMG_1", length: 5)])
        d.arrange("jméno") { $0.call("77AB.mov", "Kuchyň", hand: true) }
        let list = d.spoken.map { Overview.Shown(name: $0.name, url: Paths.mediaURL($0.media), file: FootageFile(key: "", name: $0.title ?? $0.media, kind: .video), words: [], signs: []) }
        XCTAssertEqual(Overview.named(list, in: d).map(\.file.name), ["rozhovor", "Kuchyň"])
    }

    func testOneBrokenFile() async throws {
        let m = try await AssistantTests.movie(), good = try await Footage.measure(Paths.mediaURL(m))
        var gone = good
        (gone.key, gone.name) = ("gone-" + UUID().uuidString, "pryc.mov")
        let list = [Overview.Shown(name: "A1", url: URL(fileURLWithPath: "/Volumes/Nikde/pryc.mov"), file: gone, words: [], signs: []), Overview.Shown(name: "A2", url: Paths.mediaURL(m), file: good, words: [], signs: [])]
        let r = try await Overview.whole(list)
        XCTAssertNotNil(r.image)
        XCTAssertTrue(r.text.contains("its picture can't be read: its file isn't on this Mac now") && r.text.contains("A2"), r.text)
        XCTAssertFalse(Storyboard.isReady(gone))
        let made = try await Overview.paper(list, title: "x"), paper = try XCTUnwrap(PDFDocument(data: made))
        XCTAssertTrue(paper.string?.contains("A2") == true)
    }

    /// Where somebody is met, and where a name is said or written. Never whose face it is.
    func testWhereANameComesFrom() throws {
        func spoken(_ t: String) -> [Spoken.Word] { t.components(separatedBy: " ").enumerated().map { Spoken.Word(text: $1, from: Double($0) * 0.4 + 2, to: Double($0) * 0.4 + 2.3) } }
        func found(_ t: String) -> [String] { let w = spoken(t); return Meeting.introductions(w).map { w[$0].map(\.text).joined(separator: " ") } }
        XCTAssertEqual(found("Dobrý den, jmenuju se Jana Nová a vedu školu. Dneska vaříme."), ["jmenuju se Jana Nová a vedu školu."])
        XCTAssertEqual(found("Já jsem Petr. Já jsem unavený."), ["Já jsem Petr."])
        XCTAssertEqual(found("Hi, I’m Anna and I'm tired. My name is Anna Bell."), ["I’m Anna and I'm tired.", "My name is Anna Bell."])
        XCTAssertEqual(found("Volám sa Ján. Jmenuju se"), ["Volám sa Ján."])
        XCTAssertEqual(found("nic takového tu není"), [])

        func moment(_ at: Double, face: Double, front: Bool = true, x: Double = 0.2) -> FootageFile.Moment {
            var m = FootageFile.Moment(at: at, light: 0.5, sharp: 10, shake: 0, pan: 0, move: 0)
            (m.face, m.front, m.faces) = (face, front, face > 0 ? 1 : 0)
            m.who = face > 0 ? [.init(x: x, y: 0.4, size: face, mouth: 0.1)] : nil
            return m
        }
        var f = FootageFile(key: "k", name: "a.mov")
        f.length = 10
        // someone passes by at 0, turns around at 1, is seen at 2 and speaks from 4
        f.moments = [moment(0, face: 0.2, x: 0.9), moment(0.5, face: 0), moment(1, face: 0.2, front: false), moment(2, face: 0.2), moment(3, face: 0.2), moment(4, face: 0.2), moment(5, face: 0.2)]
        f.moments[0].front = false
        let words = [Spoken.Word(text: "Ahoj", from: 4.1, to: 4.6)]
        var m = try XCTUnwrap(Meeting.first(f, words))
        XCTAssertEqual(m.at, 4)
        XCTAssertTrue(m.speaks)
        XCTAssertEqual(m.side, "on the left")
        m = try XCTUnwrap(Meeting.first(f, []))
        XCTAssertEqual(m.at, 2)
        XCTAssertFalse(m.speaks)
        f.moments = [moment(0, face: 0.03), moment(1, face: 0.03)]
        XCTAssertNil(Meeting.first(f, words))

        // a badge in the picture (the Mac gets its reading ready for most of a minute, so only when somebody asks:
        // TEST_RUNNER_BOMBOCUT_READ=1 before xcodebuild)
        guard ProcessInfo.processInfo.environment["BOMBOCUT_READ"] != nil else { return }
        let c = try XCTUnwrap(CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.setFillColor(CGColor(gray: 0.3, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        XCTAssertNil(Meeting.reads(try XCTUnwrap(c.makeImage())))
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 400, y: 200, width: 420, height: 120))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        ("Jana Nová" as NSString).draw(at: CGPoint(x: 440, y: 225), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 56), .foregroundColor: NSColor.black])
        XCTAssertEqual(Meeting.reads(try XCTUnwrap(c.makeImage())), "Jana Nová")
    }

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
