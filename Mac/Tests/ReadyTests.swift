import AVFoundation
import XCTest
@testable import Bombocut

/// Footage the person dropped into the window, and a model that wants to work with it: no folder was let in, nothing was
/// measured yet, and the project may be from an older version. (The voice is the Mac's own, the words of the speech model
/// are given here: it isn't on every Mac.)
@MainActor
final class ReadyTests: XCTestCase {
    private var store: DocStore!
    private static var heard = 0
    private static let said: [(String, Double, Double)] = [("dobrý", 0.3, 0.6), ("den", 0.65, 0.9), ("jmenuju", 1.0, 1.4), ("se", 1.42, 1.5), ("Zkouška", 1.55, 2.1)]

    override func setUp() async throws {
        store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString))
        for u in Folders.children(of: Paths.projects) { try? FileManager.default.removeItem(at: u) }
        Self.heard = 0
        Footage.hears = { true }
        Footage.ears = { _, _, _ in
            Self.heard += 1
            return Self.said.map { Spoken.Word(text: $0.0, from: $0.1, to: $0.2) }
        }
    }

    override func tearDown() async throws {
        Footage.hears = { Footage.transcribes && SpeechModels.complete(.parakeet) }
        Footage.ears = { try await Listening.words($0, length: $1, language: $2) }
        Footage.eyes = { try await Watching.watch($0, filter: $1, kept: $2, progress: $3) }
        Patience.limit = 45
    }

    /// Someone speaking in a picture, under a name like the window gives. Each time another file.
    static func talk(_ text: String) async throws -> String {
        let name = UUID().uuidString + ".mov", voice = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", voice.path, text]
        try say.run()
        while say.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        defer { try? FileManager.default.removeItem(at: voice) }
        let film = AVURLAsset(url: Paths.mediaURL(try await AssistantTests.movie())), sound = AVURLAsset(url: voice), both = AVMutableComposition()
        let v = try await film.loadTracks(withMediaType: .video)[0], a = try await sound.loadTracks(withMediaType: .audio)[0]
        let length = min(try await sound.load(.duration), try await film.load(.duration))
        try both.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: v, at: .zero)
        try both.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: a, at: .zero)
        try await AVAssetExportSession(asset: both, presetName: AVAssetExportPreset640x480)!.export(to: Paths.mediaURL(name), as: .mov)
        return name
    }

    private static let line = "Hello, my name is Test and I am speaking to you from this window for a while."

    /// A project with this footage in the window's list, nothing on the timeline.
    private func dropped(_ files: [String]) throws -> UUID {
        var d = ProjectDoc(Project(name: "Okno"))
        d.know(files.enumerated().map { Listed(media: $1, title: "C000\($0 + 1)", length: 4) })
        try store.add(d)
        return d.project.id
    }

    private func connect(_ s: DocStore? = nil, folders: [URL]? = nil) async throws -> (String, [String: Any]) async throws -> (text: String, error: Bool) {
        let a = Assistant(store: s ?? store), server = a.server()
        if let folders { a.folders = folders }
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

    /// The whole way of 2026-12-23: footage dropped into the window, no folder let in, and Claude makes a video with
    /// captions from it. It used to end with "nothing is said in these clips".
    func testAModelWorksWithFootageFromTheWindow() async throws {
        let id = try dropped([try await Self.talk(Self.line)]), call = try await connect(), p = String(id.uuidString.prefix(8))
        let look = try await call("look", ["project": p])
        XCTAssertTrue(look.text.contains("A1 \"C0001\""), look.text)
        let known = try await call("footage", ["project": p])
        XCTAssertFalse(known.error, known.text)
        XCTAssertTrue(known.text.contains("A1 C0001") && known.text.contains("w1-5") && known.text.contains("dobrý den") && known.text.contains("LUFS"), known.text)
        let words = try await call("words", ["project": p, "src": "A1"])
        XCTAssertTrue(words.text.contains("5@") && words.text.contains("Zkouška"), words.text)
        let read = try await call("words", ["project": p, "src": "A1", "sentences": true])
        XCTAssertTrue(read.text.contains("dobrý den"), read.text)
        let edit = try await call("edit", ["project": p, "job": "Zkouška", "title": "Střih", "edits": [["do": "insert_words", "src": "A1", "from": 1, "to": 5, "after": "start", "as": "x"], ["do": "captions"]]])
        XCTAssertFalse(edit.error, edit.text)
        let after = try await call("look", ["project": p, "captions": true])
        XCTAssertTrue(after.text.contains("w1-5"), after.text)
        let doc = try await store.copy(id)
        XCTAssertEqual(doc.project.captionTracks.first?.words.map(\.text).joined(separator: " ").lowercased(), "dobrý den jmenuju se zkouška")
        XCTAssertEqual(Self.heard, 1)
    }

    /// A project saved by a version that knew nothing about this: it opens whole, and its footage gets words too, on the
    /// timeline or not.
    func testAnOlderProjectGetsWhatItMissed() async throws {
        let a = try await Self.talk(Self.line), b = try await Self.talk("And another one, somebody is talking here as well.")
        var p = Project(name: "Starý")
        p.clips = [Clip(mediaFile: a, sourceDuration: 3)]
        var d = ProjectDoc(p)
        d.know([Listed(media: b, title: "C0002", length: 3)])
        try d.perform([.volume(clip: p.clips[0].id, to: 0.5)], what: "tišeji")
        try store.add(d)
        // as the older version wrote it: only a name, the file and no words
        let at = store.root.appendingPathComponent("\(p.id.uuidString)/state.json")
        var state = try JSONSerialization.jsonObject(with: Data(contentsOf: at)) as! [String: Any]
        state["spoken"] = [["name": "A1", "media": a, "words": []], ["name": "A2", "media": b, "words": [], "title": "C0002", "length": 3]]
        try JSONSerialization.data(withJSONObject: state).write(to: at)

        let call = try await connect(), id = String(p.id.uuidString.prefix(8))
        for n in ["A1", "A2"] { let w = try await call("words", ["project": id, "src": n]); XCTAssertTrue(w.text.contains("5 words"), w.text) }
        let e = try await call("edit", ["project": id, "job": "Titulky", "title": "Titulky", "edits": [["do": "captions"]]])
        XCTAssertFalse(e.error, e.text)
        let doc = try await store.copy(p.id)
        XCTAssertEqual(doc.project.clips.first?.volume, 0.5)
        XCTAssertEqual(doc.log.map(\.what), ["tišeji", "Titulky"])
        XCTAssertEqual(doc.spoken.map(\.name), ["A1", "A2"])
        XCTAssertTrue(doc.spoken.allSatisfy { $0.key != nil && $0.words.count == 5 })
    }

    /// The program with the model in it gives up after about a minute. The answer comes before that and says how it goes,
    /// the work goes on.
    func testAnAnswerNeverTakesLong() async throws {
        let id = try dropped([try await Self.talk(Self.line)]), call = try await connect(), p = String(id.uuidString.prefix(8))
        Footage.ears = { _, _, _ in
            Self.heard += 1
            try await Task.sleep(for: .seconds(3))
            return Self.said.map { Spoken.Word(text: $0.0, from: $0.1, to: $0.2) }
        }
        Patience.limit = 1
        let began = Date(), first = try await call("words", ["project": p, "src": "A1"])
        XCTAssertLessThan(Date().timeIntervalSince(began), 2)
        XCTAssertTrue(first.text.contains("still getting the footage ready: 0 of 1"), first.text)
        let no = try await call("edit", ["project": p, "job": "x", "title": "x", "edits": [["do": "insert_words", "src": "A1", "from": 1, "to": 2, "after": "start"]]])
        XCTAssertTrue(no.error && no.text.contains("nothing was done") && no.text.contains("ask again"), no.text)
        var text = first.text
        for _ in 0..<12 where !text.contains("5 words") { text = try await call("words", ["project": p, "src": "A1"]).text }
        XCTAssertTrue(text.contains("5 words"), text)
        XCTAssertEqual(Self.heard, 1)
    }

    /// Any long tool: the same call again gets what the first one made, it isn't done twice.
    func testLongWorkIsPickedUp() async throws {
        Patience.limit = 0.2
        let patience = Patience()
        var runs = 0
        func ask() async throws -> String {
            let out = try await patience.run("export", ["project": "x", "size": "full"]) {
                runs += 1
                Patience.meter?.tell(0.4, "C0001")
                try await Task.sleep(for: .milliseconds(500))
                return .text("hotovo")
            }
            if case .text(let t) = out { return t } else { return "" }
        }
        let first = try await ask()
        XCTAssertTrue(first.contains("still working on it: 40 %, C0001"), first)
        var last = ""
        for _ in 0..<5 where last != "hotovo" { last = try await ask() }
        XCTAssertEqual(last, "hotovo")
        XCTAssertEqual(runs, 1)
    }

    /// Calls that come at once: a long one doesn't hold the others, what comes after a change sees the change, and a
    /// result nobody took isn't given out once the project is different.
    func testCallsThatComeTogether() async throws {
        let patience = Patience()
        var order: [String] = [], stamp = Date()
        func ask(_ tool: String, _ args: [String: Any] = ["project": "x"], changes: Bool = false, makes: Bool = false, ms: Int = 10) async throws -> String {
            let out = try await patience.run(tool, args, changes: changes, makes: makes, stamp: { stamp }) {
                try await Task.sleep(for: .milliseconds(ms))
                order.append(tool)
                if changes { stamp = Date() }
                return .text("\(tool) \(order.count)")
            }
            if case .text(let t) = out { return t } else { return "" }
        }
        // (long enough for the others to be over on a slow machine too)
        let a = Task { try await ask("storyboard", ms: 2500) }
        try await Task.sleep(for: .milliseconds(50))
        let b = Task { try await ask("edit", changes: true, ms: 150) }, c = Task { try await ask("edit", changes: true, ms: 10) }
        try await Task.sleep(for: .milliseconds(50))
        let d = Task { try await ask("look") }, e = Task { try await ask("look", ["project": "y"]) }
        for t in [a, b, c, d, e] { _ = try await t.value }
        XCTAssertEqual(order, ["look", "edit", "edit", "look", "storyboard"])

        // given up on, then the same again: done once
        order = []
        let gone = Task { try await ask("edit", changes: true, ms: 200) }
        try await Task.sleep(for: .milliseconds(50))
        gone.cancel()
        let left = await gone.result
        XCTAssertThrowsError(try left.get())
        try await Task.sleep(for: .milliseconds(250))
        var t = try await ask("edit", changes: true)
        XCTAssertEqual(t, "edit 1")
        XCTAssertEqual(order, ["edit"])

        // a look nobody took, and the project changed since
        order = []
        Patience.limit = 0.05
        t = try await ask("look", ms: 150)
        XCTAssertTrue(t.contains("still working"), t)
        t = try await ask("export", makes: true, ms: 150)
        XCTAssertTrue(t.contains("still working"), t)
        try await Task.sleep(for: .milliseconds(300))
        stamp = Date()
        Patience.limit = 5
        t = try await ask("look")
        XCTAssertEqual(t, "look 3")
        t = try await ask("export", makes: true)
        XCTAssertTrue(t.hasPrefix("export 2\nnote: the project was changed after this began"), t)
        XCTAssertEqual(order.filter { $0 == "export" }.count, 1)
    }

    /// The line itself: a question asked during long work is answered at once, a call that was given up gets no answer.
    func testTheLineIsNeverBusy() async throws {
        let slow = BomboTool(name: "slow", title: "", description: "", schema: [:], readOnly: true) { _ in try await Task.sleep(for: .milliseconds(400)); return .text("done") }
        let server = MCPServer(tools: [slow])
        var said: [String] = []
        func send(_ m: String, _ id: Int?, _ params: [String: Any] = [:]) throws {
            var x: [String: Any] = ["jsonrpc": "2.0", "method": m, "params": params]
            if let id { x["id"] = id }
            server.take(try JSONSerialization.data(withJSONObject: x)) { d in said.append("\((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["id"] ?? "?")") }
        }
        try send("tools/call", 1, ["name": "slow"])
        try send("tools/call", 2, ["name": "slow"])
        try send("ping", 3)
        try send("notifications/cancelled", nil, ["requestId": 2])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(said, ["3"])
        await server.rest()
        XCTAssertEqual(said, ["3", "1"])
    }

    /// Looking at a project writes nothing: the window watches the folder and would wake itself up for ever.
    func testLookingWritesNothing() async throws {
        let id = try dropped([try await AssistantTests.movie()]), at = store.root.appendingPathComponent("\(id.uuidString)/state.json")
        _ = try await store.copy(id)
        func written() throws -> Date { try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: at.path)[.modificationDate] as? Date) }
        let was = try written()
        try await Task.sleep(for: .milliseconds(30))
        for _ in 0..<3 { _ = try await store.copy(id) }
        XCTAssertEqual(try written(), was)
        try await store.session(id) { $0.know([Listed(media: "dalsi.mov", title: "C0002", length: 2)]) }
        XCTAssertGreaterThan(try written(), was)
        let names = try await store.copy(id).spoken.map(\.name)
        XCTAssertEqual(names, ["A1", "A2"])
    }

    /// When the words can't be written down, everything else that was measured stays. Another language is heard anew.
    func testWordsThatFailAndAnotherLanguage() async throws {
        let m = try await Self.talk(Self.line), url = Paths.mediaURL(m)
        Footage.ears = { _, _, _ in Self.heard += 1; throw EditError("nejde to") }
        do { try await Footage.measure(media: m, language: "cs"); XCTFail() } catch { XCTAssertEqual((error as? EditError)?.text, "nejde to") }
        let s = Spoken(name: "A1", media: m, words: []), half = try XCTUnwrap(Footage.known(s))
        XCTAssertTrue(half.unheard == true && !half.moments.isEmpty && half.length > 1)
        XCTAssertTrue(Footage.isMute(s))
        let watched = half.moments.count
        Footage.ears = { _, _, l in Self.heard += 1; return [Spoken.Word(text: l == "en" ? "hello" : "ahoj", from: 0.3, to: 0.8)] }
        var f = try await Footage.measure(url, language: "cs")
        XCTAssertEqual(f.words.map(\.text), ["ahoj"])
        f = try await Footage.measure(url, language: "en")
        XCTAssertEqual(f.words.map(\.text), ["hello"])
        f = try await Footage.measure(url, language: "en")
        XCTAssertEqual([f.moments.count, Self.heard], [watched, 3])
    }

    /// Without the speech model everything else is there, the model is told what the person has to do, and when it comes,
    /// only the words are made.
    func testWithoutTheSpeechModel() async throws {
        Footage.hears = { false }
        let id = try dropped([try await Self.talk(Self.line)]), call = try await connect(), p = String(id.uuidString.prefix(8))
        let words = try await call("words", ["project": p, "src": "A1"])
        XCTAssertTrue(words.text.contains("Nastavení") && words.text.contains("650 MB"), words.text)
        let known = try await call("footage", ["project": p])
        XCTAssertTrue(known.text.contains("LUFS") && known.text.contains("isn't written down yet"), known.text)
        XCTAssertFalse(known.text.contains("ONLY NOISE"), known.text)
        let no = try await call("edit", ["project": p, "job": "x", "title": "x", "edits": [["do": "insert", "src": "A1", "from": 0, "to": 2, "after": "start"], ["do": "captions"]]])
        XCTAssertTrue(no.error && no.text.contains("Nastavení"), no.text)
        let cut = try await call("edit", ["project": p, "job": "x", "title": "x", "edits": [["do": "insert", "src": "A1", "from": 0, "to": 2, "after": "start"]]])
        XCTAssertFalse(cut.error, cut.text)
        XCTAssertEqual(Self.heard, 0)
        Footage.hears = { true }
        let now = try await call("words", ["project": p, "src": "A1"])
        XCTAssertTrue(now.text.contains("5 words"), now.text)
    }

    /// The window and the line to a model at the same file: the second one waits and takes what the first one found.
    func testTwoProgramsDontMeasureTheSameFile() async throws {
        let m = try await Self.talk(Self.line), url = Paths.mediaURL(m), key = try Footage.key(url)
        Footage.ears = { _, _, _ in
            Self.heard += 1
            try await Task.sleep(for: .milliseconds(400))
            return []
        }
        async let a = Footage.measure(url), b = Footage.measure(url), c = Footage.measure(media: m)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNotNil(InWork.now()[m])
        _ = try await (a, b, c)
        XCTAssertEqual(Self.heard, 1)
        XCTAssertTrue(InWork.now().isEmpty)
        // another program that holds it
        var done = false
        let hold = Task { try await InWork.alone(key, m) { _ in try await Task.sleep(for: .milliseconds(500)) } }
        try await Task.sleep(for: .milliseconds(100))
        let mine = Task { _ = try await Footage.measure(url, again: true); done = true }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(done)
        try await hold.value
        try await mine.value
        XCTAssertTrue(done)
    }

    /// Words the person corrected in the captions stay, the rest of the file comes around them, and a model that counted
    /// the words before that is stopped.
    func testWordsOfThePersonStay() async throws {
        func w(_ t: String, _ a: Double) -> Spoken.Word { .init(text: t, from: a, to: a + 0.3) }
        let own = [w("Bombocut", 5), w("umí", 5.4)], all = [w("ahoj", 1), w("bomba", 5.02), w("cat", 5.2), w("umí", 5.4), w("ehm", 5.7), w("konec", 9)]
        XCTAssertEqual(Spoken.whole(own, all).map(\.text), ["ahoj", "Bombocut", "umí", "konec"])
        XCTAssertEqual(Spoken.whole([], all), all)

        let id = try dropped([try await Self.talk(Self.line)]), call = try await connect(), p = String(id.uuidString.prefix(8))
        _ = try await call("words", ["project": p, "src": "A1"])
        try await store.session(id) { d in try d.heard((d.spoken[0].words + [Spoken.Word(text: "navíc", from: 2.4, to: 2.6)]), in: d.spoken[0].media) }
        let no = try await call("edit", ["project": p, "job": "x", "title": "x", "edits": [["do": "insert_words", "src": "A1", "from": 1, "to": 2, "after": "start"]]])
        XCTAssertTrue(no.error && no.text.contains("Read words again"), no.text)
    }

    /// Something that can't be measured doesn't stop the rest, and it is said.
    func testAMissingFileIsNamed() async throws {
        let id = try dropped([try await Self.talk(Self.line), "není.mov"]), call = try await connect(), p = String(id.uuidString.prefix(8))
        let all = try await call("footage", ["project": p])
        XCTAssertTrue(all.text.contains("w1-5") && all.text.contains("A2 \"C0002\" can't be measured"), all.text)
    }

    /// The picture of an hour of talk takes many minutes, its words one. Words of all the files come first, a model cuts
    /// by them and sees the storyboard, and what needs the picture says so instead of guessing.
    func testWordsComeBeforeThePicture() async throws {
        let held = Held(), files = [try await Self.talk(Self.line), try await Self.talk("Another one, somebody is talking here as well."), try await Self.talk("And the third one, a little different again.")]
        Footage.eyes = { u, l, k, p in
            await held.wait()
            return try await Watching.watch(u, filter: l, kept: k, progress: p)
        }
        let id = try dropped(files), call = try await connect(), p = String(id.uuidString.prefix(8)), began = Date()
        Ready.shared.want(try await store.copy(id).spoken)
        for n in ["A1", "A2", "A3"] { let w = try await call("words", ["project": p, "src": n]); XCTAssertTrue(w.text.contains("5 words") && !w.text.contains("NOTE"), w.text) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 15)
        XCTAssertEqual(Self.heard, 3)
        let spoken = try await store.copy(id).spoken, part = try XCTUnwrap(Ready.shared.part(spoken))
        XCTAssertTrue(!part.hears && part.done == 0 && part.all == 3 && part.part > 0.3 && part.part < 0.5, "\(part)")

        Patience.limit = 3
        let look = try await call("look", ["project": p])
        XCTAssertTrue(look.text.contains("still measures the picture of A1") && look.text.contains("storyboard"), look.text)
        let all = try await call("footage", ["project": p])
        XCTAssertTrue(all.text.contains("w1-5") && all.text.contains("the picture isn't measured yet"), all.text)
        let put = try await call("edit", ["project": p, "job": "x", "title": "x", "edits": [["do": "insert_words", "src": "A1", "from": 1, "to": 3, "after": "start"]]])
        XCTAssertFalse(put.error, put.text)
        let night = try await call("edit", ["project": p, "job": "x", "title": "x", "edits": [["do": "off", "clip": ["night": true]]]])
        XCTAssertTrue(night.error && night.text.contains("need to know what is in the picture"), night.text)
        Patience.limit = 45
        let first = try XCTUnwrap(Footage.known(spoken[0])), url = Paths.mediaURL(files[0]), rough = try await Storyboard.board(url, first)
        XCTAssertTrue(first.unseen == true && rough.rough == true && !rough.cells.isEmpty)

        // a folder the same way
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent("C0009.mov"))
        Patience.limit = 3
        let there = try await connect(folders: [folder])("footage", ["folder": folder.path])
        XCTAssertTrue(there.text.contains("still measures the picture of C0009.mov") && there.text.contains("w1-5"), there.text)
        Patience.limit = 45

        // new footage doesn't wait for the picture of what was there before
        let late = Spoken(name: "A4", media: try await Self.talk("This one came later than the others."), words: [])
        Ready.shared.want([late])
        let end = Date(timeIntervalSinceNow: 15)
        while !Ready.isHeard(late), Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(Ready.isHeard(late) && !Ready.isDone(late))

        await held.open()
        let left = await Ready.shared.wait(spoken + [late], 60)
        XCTAssertNil(left)
        XCTAssertNil(Ready.shared.unseen(spoken + [late]))
        XCTAssertEqual(Self.heard, 4)
        let whole = try XCTUnwrap(Footage.known(spoken[0])), fine = try await Storyboard.board(url, whole)
        XCTAssertTrue(whole.unseen == nil && !whole.moments.isEmpty && whole.words == first.words)
        XCTAssertTrue(fine.rough == nil && fine.cells.map(\.from) == rough.cells.map(\.from))
        let after = try await call("footage", ["project": p])
        XCTAssertFalse(after.text.contains("isn't measured yet") || after.text.contains("NOTE"), after.text)
    }

    /// Closed in the middle of long footage, the app goes on from there, and finds the same as in one go.
    func testThePictureGoesOnWhereItStopped() async throws {
        let u = Paths.mediaURL(try await AssistantTests.movie()), kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: kept); Watching.piece = 300 }
        let whole = try await Watching.watch(u, filter: nil)
        Watching.piece = 1
        let pieces = try await Watching.watch(u, filter: nil, kept: kept)
        XCTAssertEqual(pieces.moments.map(\.at), whole.moments.map(\.at))
        XCTAssertEqual(pieces.steps.map(\.at), whole.steps.map(\.at))
        XCTAssertEqual(pieces.night, whole.night)
        for (a, b) in zip(pieces.steps.dropFirst(), whole.steps.dropFirst()) { XCTAssertEqual(a.x, b.x, accuracy: 0.05); XCTAssertEqual(a.y, b.y, accuracy: 0.05) }
        // (what is left on the disk is everything but the last piece)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        nonisolated(unsafe) var first: Double?
        let rest = try await Watching.watch(u, filter: nil, kept: kept) { p in if first == nil { first = p } }
        XCTAssertGreaterThan(try XCTUnwrap(first), 0.3)
        XCTAssertEqual(rest.moments, pieces.moments)
        XCTAssertEqual(rest.steps, pieces.steps)
    }

    private actor Held {
        private var isOpen = false, waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
        func open() { isOpen = true; waiting.forEach { $0.resume() }; waiting = [] }
    }

    /// While the person plays or exports, footage gets ready slower, whichever program measures it.
    func testPlayingComesFirst() {
        XCTAssertFalse(Gentle.isOn)
        Gentle.set(true)
        XCTAssertTrue(Gentle.isOn)
        Gentle.set(true)
        Gentle.set(false)
        XCTAssertFalse(Gentle.isOn)
    }
}
