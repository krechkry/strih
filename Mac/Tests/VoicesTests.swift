import XCTest
@testable import Bombocut

/// Who speaks: turns with prints of voices made here (the model that makes them from sound isn't on every Mac), how they
/// are put together, and what a model and the person read from it.
@MainActor
final class VoicesTests: XCTestCase {
    private var store: DocStore!

    override func setUp() async throws {
        store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString))
        for u in Folders.children(of: Paths.projects) { try? FileManager.default.removeItem(at: u) }
        Footage.hears = { true }
        Footage.ears = { _, _, _ in Self.words }
        Footage.tells = { true }
    }
    override func tearDown() async throws {
        Footage.hears = { Footage.transcribes && SpeechModels.complete(.parakeet) }
        Footage.ears = { try await Listening.words($0, length: $1, language: $2) }
        Footage.tells = { Footage.transcribes && VoicesModel.isHere }
        Footage.tongues = { try await Telling.voices($0, $1) }
    }

    /// What a voice sounds like: its own direction, and a little noise (the same every time).
    private struct Throat {
        var seed: UInt64
        private mutating func next() -> Float {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int64(bitPattern: seed) >> 40) / Float(1 << 23)
        }
        static func voice(_ n: UInt64) -> [Float] { var t = Throat(seed: n &* 7919 &+ 1); return VoiceSorting.unit((0..<256).map { _ in t.next() }) }
        mutating func says(_ voice: [Float], noise: Float) -> [Float] {
            let other = VoiceSorting.unit((0..<256).map { _ in next() })
            return VoiceSorting.unit(zip(voice, other).map { $0 + $1 * noise })
        }
    }
    private static let a = Throat.voice(1), b = Throat.voice(2), c = Throat.voice(3)

    /// "Kolik vám je? Třicet let. A co děláte? Stavím domy." The first asks, the second answers.
    private static let words: [Spoken.Word] = [("Kolik", 0.2, 0.4), ("vám", 0.42, 0.55), ("je?", 0.57, 0.7), ("Třicet", 0.9, 1.2), ("let.", 1.22, 1.4),
                                               ("A", 1.6, 1.65), ("co", 1.67, 1.8), ("děláte?", 1.82, 2.1), ("Stavím", 2.3, 2.6), ("domy.", 2.62, 2.9)].map { Spoken.Word(text: $0.0, from: $0.1, to: $0.2) }
    private static func interview(_ x: [Float], _ y: [Float]) -> FileVoices {
        FileVoices(turns: [.init(voice: 0, from: 0.2, to: 0.72, sure: true), .init(voice: 1, from: 0.88, to: 1.42, sure: true),
                           .init(voice: 0, from: 1.58, to: 2.12, sure: true), .init(voice: 1, from: 2.28, to: 2.92, sure: true)],
                   voices: [.init(print: x, seconds: 1.1), .init(print: y, seconds: 1.2)])
    }

    // MARK: One file

    func testTurnsFindTheirVoice() {
        var t = Throat(seed: 5), heard: [VoiceSorting.Heard] = [], truth: [Int] = [], at = 0.0
        for k in 0..<40 {
            let asks = k % 2 == 0, long = asks ? 1.4 : 6.0
            heard.append(.init(from: at, to: at + long, print: t.says(asks ? Self.a : Self.b, noise: asks ? 0.9 : 0.5)))
            truth.append(asks ? 0 : 1)
            at += long + 0.4
        }
        // a cough, and both at once
        heard.append(.init(from: at, to: at + 0.4, print: t.says(Self.c, noise: 1.5)))
        heard.append(.init(from: at + 1, to: at + 4, print: t.says(Self.a, noise: 0.8)))
        heard.append(.init(from: at + 1.2, to: at + 3.8, print: t.says(Self.b, noise: 0.8)))
        let f = VoiceSorting.sort(heard)
        XCTAssertEqual(f.voices.count, 2)
        for (h, v) in zip(heard, truth) { XCTAssertEqual(f.who(h.from + 0.3, h.from + 0.6), .one(v), "\(h.from)") }
        XCTAssertEqual(f.who(at + 2, at + 2.3), .both([0, 1]))
        if case .one = f.who(at + 0.1, at + 0.3) { XCTFail("nobody knows who coughs") }
        XCTAssertGreaterThan(VoiceSorting.like(f.voices[0].print, Self.a), 0.8)
        XCTAssertEqual(VoiceSorting.sort([]), FileVoices())
    }

    func testOneVoiceIsOne() {
        var t = Throat(seed: 9)
        let f = VoiceSorting.sort((0..<30).map { k in .init(from: Double(k) * 4, to: Double(k) * 4 + (k % 3 == 0 ? 1 : 3.5), print: t.says(Self.a, noise: 0.8)) })
        XCTAssertEqual(f.voices.count, 1)
        XCTAssertTrue(f.turns.allSatisfy { $0.voice == 0 })
    }

    func testWordsInARow() {
        let f = Self.interview(Self.a, Self.b)
        XCTAssertEqual(f.runs(Self.words), [.init(words: 0..<3, who: .one(0)), .init(words: 3..<5, who: .one(1)), .init(words: 5..<8, who: .one(0)), .init(words: 8..<10, who: .one(1))])
        // a short "mhm" over a sentence doesn't break it, a long one is told
        func w(_ l: [(Double, Double, FileVoices.Who)]) -> [FileVoices.Who] { FileVoices.runs(l).map(\.who) }
        XCTAssertEqual(w([(0, 1, .one(0)), (1, 1.3, .both([0, 1])), (1.3, 2, .one(0))]), [.one(0)])
        XCTAssertEqual(w([(0, 1, .one(0)), (1, 3, .both([0, 1])), (3, 4, .one(0))]), [.one(0), .both([0, 1]), .one(0)])
        XCTAssertEqual(w([(0, 1, .one(0)), (1, 1.3, .one(1)), (1.3, 2, .one(0))]), [.one(0), .one(1), .one(0)])
        // far from every turn nobody knows
        XCTAssertEqual(f.who(9, 9.2), .unsure(nil))
        XCTAssertEqual(FileVoices(turns: [.init(voice: 1, from: 0, to: 1, sure: false)]).who(0.2, 0.5), .unsure(1))
    }

    func testLaughterIsNobodysWords() {
        let h = [VoiceSorting.Heard(from: 0.2, to: 0.7, print: [1]), .init(from: 5, to: 7, print: [1]), .init(from: 0.9, to: 1.4, print: [1])]
        XCTAssertEqual(Telling.spoken(h, Self.words).map(\.from), [0.2, 0.9])
    }

    // MARK: More files

    func testTheSameVoiceElsewhere() throws {
        var t = Throat(seed: 3)
        let one = Self.interview(Self.a, Self.b), two = Self.interview(t.says(Self.b, noise: 0.4), Self.c)
        var cast = Cast([("k1", one, []), ("k2", two, [])])
        XCTAssertEqual(cast.people.map { $0.places.map(\.key) }, [["k1"], ["k1", "k2"], ["k2"]])
        XCTAssertEqual(cast.runs("k2", Self.words).map(\.who), [.one(1), .one(2), .one(1), .one(2)])
        XCTAssertEqual(cast.say("k1", Self.words, 0..<5), "v1: Kolik vám je? v2: Třicet let.")
        XCTAssertEqual(cast.about("k2"), "v2 1 s, v3 1 s")
        // two voices of one file are never one person
        XCTAssertEqual(Cast([("k1", FileVoices(voices: [one.voices[0]]), []), ("k2", Self.interview(Self.a, t.says(Self.a, noise: 0.5)), [])]).people.count, 2)
        // a name holds in every file, and the person goes before a model
        cast = Cast([("k1", one, [.init(name: "Host", print: Self.b, by: "claude", at: .now)]), ("k2", two, [.init(name: "Jana", print: Self.b, by: nil, at: .distantPast)])])
        XCTAssertEqual(cast.people.map(\.name), [nil, "Jana", nil])
        XCTAssertEqual(cast.tag(.both([0, 1])), "v1+Jana")
        XCTAssertEqual(cast.tag(.unsure(1)), "Jana?")
        XCTAssertEqual(cast.label(.unsure(0), czech: true), "Hlas 1?")
        XCTAssertEqual(cast.label(.both([0, 2]), czech: false), "Voice 1 + Voice 3")
        // two numbers with one name are one voice for whoever reads
        cast = Cast([("k1", one, [.init(name: "Jana", print: Self.a, by: nil, at: .now), .init(name: "Jana", print: Self.b, by: nil, at: .now)])])
        XCTAssertFalse(cast.isMore)
        XCTAssertEqual(cast.runs("k1", Self.words).count, 1)
        // one voice: nothing is written before the words
        XCTAssertEqual(Cast([("k", FileVoices(turns: [.init(voice: 0, from: 0, to: 3, sure: true)], voices: [one.voices[0]]), [])]).say("k", Self.words, 0..<3), "Kolik vám je?")
    }

    // MARK: What a model reads

    private func dropped(_ files: [String]) throws -> String {
        var d = ProjectDoc(Project(name: "Rozhovor"))
        d.know(files.enumerated().map { Listed(media: $1, title: "C000\($0 + 1)", length: 4) })
        try store.add(d)
        return String(d.project.id.uuidString.prefix(8))
    }
    private func connect() async throws -> (String, [String: Any]) async throws -> (text: String, error: Bool) {
        let a = Assistant(store: store), server = a.server()
        func send(_ m: String, _ params: [String: Any]) async throws -> [String: Any] {
            let r = await server.handle(try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": m, "params": params]))
            return try JSONSerialization.jsonObject(with: XCTUnwrap(r)) as! [String: Any]
        }
        _ = try await send("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "tester", "version": "1"]])
        return { tool, args in
            _ = a
            let reply = try await send("tools/call", ["name": tool, "arguments": args]), result = try XCTUnwrap(reply["result"] as? [String: Any], "\(reply)")
            return ((result["content"] as! [[String: Any]]).compactMap { $0["text"] as? String }.joined(), result["isError"] as! Bool)
        }
    }

    /// "Keep only the answers, cut the questions out."
    func testOnlyTheAnswersStay() async throws {
        Footage.tongues = { _, _ in Self.interview(Self.a, Self.b) }
        let file = try await ReadyTests.talk("How old are you? Thirty. And what do you do? I build houses."), p = try dropped([file]), call = try await connect()
        let read = try await call("words", ["project": p, "src": "A1", "sentences": true])
        XCTAssertTrue(read.text.contains("voices: v1 1 s, v2 1 s"), read.text)
        XCTAssertTrue(read.text.contains("v1: Kolik vám je?") && read.text.contains("v2: Stavím domy."), read.text)
        let words = try await call("words", ["project": p, "src": "A1"])
        XCTAssertTrue(words.text.contains("[v1]") && words.text.contains("[v2]"), words.text)
        let known = try await call("footage", ["project": p])
        XCTAssertTrue(known.text.contains("voices: v1 1 s, v2 1 s") && known.text.contains(" v1 \"Kolik vám je?\"") && known.text.contains(" v2 \"Třicet let.\""), known.text)
        let named = try await call("voices", ["project": p, "names": ["v1": "Moderátor", "v2": "Host"]])
        XCTAssertTrue(named.text.contains("v1 = Moderátor speaks 1 s: A1 1 s"), named.text)
        let put = try await call("edit", ["project": p, "job": "Odpovědi", "title": "Odpovědi", "edits": [["do": "insert_words", "src": "A1", "from": 1, "to": 10, "after": "start"], ["do": "cut_words", "src": "A1", "from": 6, "to": 8], ["do": "cut_words", "src": "A1", "from": 1, "to": 3], ["do": "captions"]]])
        XCTAssertFalse(put.error, put.text)
        let doc = try await store.copy(try store.find(p).id)
        XCTAssertEqual(doc.project.captionTracks.first?.words.map { $0.text.lowercased().trimmingCharacters(in: .punctuationCharacters) }, ["třicet", "let", "stavím", "domy"])
        // the window sees the same, with the names
        let who = Assistant.cast(doc)
        XCTAssertEqual(who.people.map(\.name), ["Moderátor", "Host"])
        // what the person calls a voice, a model doesn't change
        try Footage.call(1, "Petr", in: who)
        let no = try await call("voices", ["project": p, "names": ["v2": "Někdo"]])
        XCTAssertTrue(no.error && no.text.contains("Petr"), no.text)
        let again = try await call("words", ["project": p, "src": "A1", "sentences": true])
        XCTAssertTrue(again.text.contains("Petr: Stavím domy."), again.text)
    }

    /// Without the model everything works as before, and it says what is missing. When it comes, older footage gets
    /// voices too and nobody listens to the words again.
    func testVoicesComeLater() async throws {
        var heard = 0
        Footage.ears = { _, _, _ in heard += 1; return Self.words }
        Footage.tells = { false }
        Footage.tongues = { _, _ in XCTFail("there is no model"); return FileVoices() }
        let p = try dropped([try await ReadyTests.talk("Somebody asks, somebody answers, and nobody knows who is who.")]), call = try await connect()
        let before = try await call("words", ["project": p, "src": "A1", "sentences": true])
        XCTAssertTrue(before.text.contains("Kolik vám je?") && before.text.contains(VoicesModel.size) && !before.text.contains("v1"), before.text)
        let none = try await call("voices", ["project": p])
        XCTAssertTrue(!none.error && none.text.contains("Kdo mluví"), none.text)
        Footage.tells = { true }
        Footage.tongues = { _, _ in Self.interview(Self.a, Self.b) }
        let after = try await call("words", ["project": p, "src": "A1", "sentences": true])
        XCTAssertTrue(after.text.contains("v2: Třicet let."), after.text)
        XCTAssertEqual(heard, 1)
    }

    /// What can't be told apart is said once, and it isn't tried again and again.
    func testVoicesThatFail() async throws {
        var tried = 0
        Footage.tongues = { _, _ in tried += 1; throw EditError("nejde to") }
        let p = try dropped([try await ReadyTests.talk("This one will not work, whatever the app does with it.")]), call = try await connect()
        for _ in 0..<2 {
            let w = try await call("words", ["project": p, "src": "A1", "sentences": true])
            XCTAssertTrue(!w.error && w.text.contains("Kolik vám je?") && w.text.contains("nejde to"), w.text)
        }
        XCTAssertEqual(tried, 1)
    }

    // MARK: The download

    func testOnlyWhatIsNeededIsDownloaded() throws {
        let s = DownloadSpec.voices
        XCTAssertTrue(s.include("Segmentation.mlmodelc/weights/weight.bin") && s.include("plda-parameters.json"))
        XCTAssertFalse(s.include("wespeaker.mlmodelc/model.mil") || s.include("README.md") || s.include("Embedding.mlpackage/Manifest.json"))
        // a damaged download is thrown away
        let f = VoicesModel.folder
        for p in VoicesModel.parts where p.hasSuffix("c") { try FileManager.default.createDirectory(at: f.appendingPathComponent(p), withIntermediateDirectories: true) }
        for (n, t) in [("FBank.mlmodelc/b", "2"), ("FBank.mlmodelc/a", "1"), ("plda-parameters.json", "3")] { try Data(t.utf8).write(to: f.appendingPathComponent(n)) }
        // (of "123", files go by their path)
        XCTAssertEqual(try VoicesModel.whole(f), "a665a45920422f9d417e4867efdc4fb8a04a1f3fff1fa07e998e86f7f7a27ae3")
        XCTAssertThrowsError(try VoicesModel.finish())
        XCTAssertFalse(VoicesModel.isHere || FileManager.default.fileExists(atPath: f.path))
    }
}
