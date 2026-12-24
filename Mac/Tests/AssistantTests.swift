import AVFoundation
import XCTest
@testable import Bombocut

/// Saving, permissions and the line for a model, with a real video made here (nothing filmed): a second of each color,
/// a tone from 0 to 2 s, 3 to 5 s and 6 to 8 s, quiet noise between.
@MainActor
final class AssistantTests: XCTestCase {
    private var store: DocStore!
    private static var made: String?
    private static let colors: [(r: Double, g: Double, b: Double)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0), (0, 1, 1), (1, 0, 1), (1, 1, 1), (0.5, 0.5, 0.5)]

    override func setUp() async throws {
        store = DocStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("edits-" + UUID().uuidString))
        for u in Folders.children(of: Paths.projects) { try? FileManager.default.removeItem(at: u) }
    }

    static func movie() async throws -> String {
        if let m = made { return m }
        Paths.ensure()
        let name = "assistant-test.mov", url = Paths.mediaURL(name)
        try? FileManager.default.removeItem(at: url)
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 180, AVVideoHeightKey: 320])
        let into = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 180, kCVPixelBufferHeightKey as String: 320])
        let rate = 48000.0, a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        for i in [v, a] { i.expectsMediaDataInRealTime = false; w.add(i) }
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
        // (picture and sound side by side: the writer wants them in step, one waiting for the other would never end)
        let picture = Task { @MainActor in for k in 0..<200 {
            let c = colors[k / 25]
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, into.pixelBufferPool!, &pb)
            CVPixelBufferLockBaseAddress(pb!, [])
            let base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb!)
            for y in 0..<320 { for x in 0..<180 { let o = y * row + x * 4; (base[o], base[o + 1], base[o + 2], base[o + 3]) = (UInt8(c.b * 235), UInt8(c.g * 235), UInt8(c.r * 235), 255) } }
            CVPixelBufferUnlockBaseAddress(pb!, [])
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            XCTAssertTrue(into.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 25)))
        }
        v.markAsFinished() }
        for k in 0..<200 {
            let n = Int(rate / 25), buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            buf.frameLength = AVAudioFrameCount(n)
            for i in 0..<n {
                let t = Double(k * n + i) / rate, loud = t < 2 || (t >= 3 && t < 5) || t >= 6
                buf.int16ChannelData![0][i] = Int16(loud ? sin(t * 2 * .pi * 300) * 9000 : Double.random(in: -20...20))
            }
            while !a.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var sb: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(rate)), presentationTimeStamp: CMTime(value: CMTimeValue(k * n), timescale: Int32(rate)), decodeTimeStamp: .invalid)
            CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription, sampleCount: n, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb)
            CMSampleBufferSetDataBufferFromAudioBufferList(sb!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buf.audioBufferList)
            XCTAssertTrue(a.append(sb!))
        }
        a.markAsFinished()
        try await picture.value
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed, "\(String(describing: w.error))")
        made = name
        return name
    }

    /// The project: the whole movie, five words said over the tones.
    private func project(_ access: Access) async throws -> UUID {
        var p = Project(name: "Zkouška")
        p.clips = [Clip(mediaFile: try await Self.movie(), sourceDuration: 8)]
        p.clips[0].fill = true
        var d = ProjectDoc(p)
        try d.heard([("ahoj", 0.2, 0.9), ("ehm", 1.2, 1.8), ("tohle", 3.1, 3.9), ("je", 4.0, 4.8), ("konec", 6.2, 7.5)].map { Spoken.Word(text: $0.0, from: $0.1, to: $0.2) }, in: p.clips[0].mediaFile)
        try store.add(d)
        try store.allow(p.id, "tester", access)
        return p.id
    }

    /// One connection of a model called `tester`.
    private func connect() async throws -> (String, [String: Any]) async throws -> (text: String, image: Data?, error: Bool) {
        let a = Assistant(store: store), s = a.server()
        var n = 0
        func send(_ m: String, _ params: [String: Any]) async throws -> [String: Any] {
            n += 1
            let line = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": n, "method": m, "params": params])
            let r = await s.handle(line)
            return try JSONSerialization.jsonObject(with: XCTUnwrap(r)) as! [String: Any]
        }
        _ = try await send("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "tester", "version": "1"]])
        return { tool, args in
            _ = a   // (the server only knows it weakly)
            let r = try await send("tools/call", ["name": tool, "arguments": args])
            let result = try XCTUnwrap(r["result"] as? [String: Any], "\(r)"), content = result["content"] as! [[String: Any]]
            return (content.compactMap { $0["text"] as? String }.joined(), (content.first { $0["type"] as? String == "image" }?["data"] as? String).flatMap { Data(base64Encoded: $0) }, result["isError"] as! Bool)
        }
    }

    /// The mean color of each picture on a sheet of one row.
    private func colors(_ jpg: Data, _ count: Int) throws -> [(r: Double, g: Double, b: Double)] {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: jpg))
        return (0..<count).map { k in
            let w = rep.pixelsWide / count, c = rep.colorAt(x: k * w + w / 2, y: rep.pixelsHigh / 2)!.usingColorSpace(.sRGB)!
            return (c.redComponent, c.greenComponent, c.blueComponent)
        }
    }

    private func isColor(_ c: (r: Double, g: Double, b: Double), _ second: Int, _ line: UInt = #line) {
        let w = Self.colors[second]
        XCTAssertTrue(abs(c.r - w.r) < 0.2 && abs(c.g - w.g) < 0.2 && abs(c.b - w.b) < 0.2, "\(c) is not the color of second \(second)", line: line)
    }

    // MARK: The line for a model

    /// Read the project, make an edit, check it on rendered frames, take it back: the whole round a model does.
    func testLookProposeSeeAndTakeBack() async throws {
        let id = try await project(Access(see: .frames, trust: .ask)), call = try await connect(), short = String(id.uuidString.prefix(8))
        let list = try await call("projects", [:])
        XCTAssertTrue(list.text.contains("\(short) \"Zkouška\" 8.00 s, you see: frames, edits: ask"), list.text)
        let look = try await call("look", ["project": short])
        XCTAssertTrue(look.text.contains("c1 0.00-8.00 A1 0.00-8.00 w1-5 \"ahoj ehm tohle je konec\""), look.text)
        let words = try await call("words", ["project": short, "src": "A1"])
        XCTAssertTrue(words.text.contains("3@3.10 tohle"), words.text)

        let p = try await call("propose", ["project": short, "base": 1, "title": "Bez ehm", "edits": [["do": "cut_words", "src": "A1", "from": 2, "to": 2, "why": "Vycpávka."]]])
        XCTAssertFalse(p.error, p.text)
        XCTAssertTrue(p.text.contains("They wait for the person"), p.text)
        // 0.9 + 0.12 to 3.1 - 0.12: the blue second (2 to 3) is gone but for its very end
        var shot = try await call("frames", ["project": short, "at": [0.5, 1.2, 2.5], "proposal": "p1"])
        for (c, s) in zip(try colors(try XCTUnwrap(shot.image), 3), [0, 3, 4]) { isColor(c, s) }
        // the project itself didn't move
        shot = try await call("frames", ["project": short, "at": [0.5, 1.2, 2.5]])
        for (c, s) in zip(try colors(try XCTUnwrap(shot.image), 3), [0, 1, 2]) { isColor(c, s) }
        let checked = try await call("check", ["project": short, "proposal": "p1"]), now = try await call("check", ["project": short])
        XCTAssertFalse(checked.text.contains("ehm"), checked.text)
        XCTAssertTrue(now.text.contains("filler \"ehm\" (A1 word 2)"), now.text)

        let back = try await call("undo", ["project": short, "proposal": "p1"])
        XCTAssertFalse(back.error, back.text)
        let after = try await call("look", ["project": short])
        // (whether the picture of the footage is measured yet has nothing to do with the project)
        func same(_ t: String) -> [Substring] { t.split(separator: "\n").filter { !$0.hasPrefix("NOTE: ") } }
        XCTAssertEqual(same(after.text), same(look.text))
        // nothing of its own to take back, and no tool to say yes
        let no = try await call("undo", ["project": short])
        XCTAssertTrue(no.error)
        XCTAssertFalse(Assistant(store: store).tools.contains { t in ["accept", "allow", "lock", "publish", "delete"].contains { t.name.contains($0) } })
    }

    /// Clips suggested from a talk wait for the window, the project stays as it was.
    func testClipsSuggestedFromATalk() async throws {
        let id = try await project(Access(see: .text, trust: .ask)), call = try await connect(), short = String(id.uuidString.prefix(8))
        let was = try await store.copy(id), s = try was.file("A1"), n = s.words.count
        var said = try await call("clips", ["project": short, "src": "A1", "clips": [["from": 1, "to": 2, "name": " První ", "why": "Zaujme"], ["from": 2, "to": n, "name": "Druhý"]]])
        XCTAssertFalse(said.error, said.text)
        let after = try await store.copy(id)
        XCTAssertEqual(after.rev, was.rev)
        XCTAssertEqual(after.project, was.project)
        let list = ClipIdea.take(id, store)
        XCTAssertEqual(list.map(\.name), ["První", "Druhý"])
        XCTAssertEqual(list.map(\.why), ["Zaujme", nil])
        XCTAssertEqual(list.map(\.who), ["tester", "tester"])
        let c = was.project.clips[0]
        let r = try XCTUnwrap(Heard.place([list[0].at], was.project))
        XCTAssertEqual(r.lowerBound, c.retime.local(atSource: max(c.inPoint, s.words[0].from)), accuracy: 0.001)
        XCTAssertEqual(r.upperBound, c.retime.local(atSource: s.words[1].to), accuracy: 0.001)
        XCTAssertTrue(ClipIdea.take(id, store).isEmpty, "taken once")
        // all of them or none, and another project's stay where they are
        for bad in [[["from": 1, "to": n + 1, "name": "x"]], [["from": 2, "to": 1, "name": "x"]], [["from": 1, "to": 2, "name": " "]], [["from": 1, "to": 2, "name": "x"], ["to": 2, "name": "x"]], []] as [[[String: Any]]] {
            said = try await call("clips", ["project": short, "src": "A1", "clips": bad])
            XCTAssertTrue(said.error, said.text)
        }
        XCTAssertTrue(ClipIdea.waiting(id, store).isEmpty)
        try ClipIdea.save(list, UUID(), store)
        XCTAssertTrue(ClipIdea.waiting(id, store).isEmpty)
        // they lie with the project's things, which go when it is deleted
        XCTAssertTrue(ClipIdea.folder(id, store).path.hasPrefix(store.root.appendingPathComponent(id.uuidString).path))
        // stopped meanwhile: nothing is written
        try store.allow(id, "tester", Access(see: .nothing, trust: .ask))
        said = try await call("clips", ["project": short, "src": "A1", "clips": [["from": 1, "to": 2, "name": "x"]]])
        XCTAssertTrue(said.error)
        XCTAssertTrue(ClipIdea.waiting(id, store).isEmpty)
    }

    /// The same from the command line, as Mac/zadani.md has it. A model stopped while it waits for the project leaves nothing.
    func testClipsFromTheCommandLine() async throws {
        let id = try await project(Access(see: .text, trust: .ask)), short = String(id.uuidString.prefix(8)), store = store!
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"[{"from": 1, "to": 2, "name": "První", "why": "Zaujme"}]"#.utf8).write(to: file)
        func run(_ list: String) async throws -> String { try await BombocutTool.run(["clips", short, "A1", list, "--as", "tester"], store: store, person: false) }
        let said = try await run("@" + file.path)
        XCTAssertTrue(said.contains("\"První\""), said)
        _ = try await run(#"{"from": 2, "to": 2, "name": "Druhý"}"#)
        let list = ClipIdea.take(id, store)
        XCTAssertEqual(list.map(\.name), ["První", "Druhý"])
        XCTAssertEqual(list.map(\.who), ["tester", "tester"])
        do { _ = try await run("první"); XCTFail("not JSON") } catch { XCTAssertEqual((error as? EditError)?.text, "the clips have to be JSON objects") }
        var going: Task<String, Error>!
        try await store.session(id) { _ in
            going = Task { try await run("@" + file.path) }
            // (it has looked at what it may do and waits for the project now)
            try await Task.sleep(for: .milliseconds(300))
            try store.allow(id, "tester", Access(see: .nothing, trust: .ask))
        }
        do { XCTFail(try await going.value) } catch { XCTAssertTrue((error as? EditError)?.text.contains("the person has just changed") == true, "\(error)") }
        XCTAssertTrue(ClipIdea.waiting(id, store).isEmpty)
    }

    func testNothingIsSeenUntilThePersonAllowsIt() async throws {
        let id = try await project(Access(see: .nothing, trust: .ask)), call = try await connect(), short = String(id.uuidString.prefix(8))
        for (tool, args) in [("look", [:]), ("versions", [:]), ("edit", ["job": "x", "title": "x", "edits": [["do": "delete", "clip": "c1"]]]), ("words", ["src": "A1"]), ("frames", ["at": [1]]), ("check", [:]), ("undo", [:]), ("clips", ["src": "A1", "clips": [["from": 1, "to": 1, "name": "x"]]]),
                             ("propose", ["base": 1, "title": "x", "edits": [["do": "delete", "clip": "c1", "why": "x"]]])] as [(String, [String: Any])] {
            let r = try await call(tool, args.merging(["project": short]) { a, _ in a })
            XCTAssertTrue(r.error && r.text.contains("the person has not let tester see"), "\(tool): \(r.text)")
            XCTAssertFalse(r.text.contains("ahoj"))
        }
        // text only: words yes, pictures no
        try store.allow(id, "tester", Access(see: .text, trust: .ask))
        var r = try await call("look", ["project": short])
        XCTAssertFalse(r.error)
        r = try await call("frames", ["project": short, "at": [1]])
        XCTAssertTrue(r.error)
        // another program has what a new project gives, or what the person said about all of them
        XCTAssertEqual(store.access(id, "other"), Access(see: .frames, trust: .direct))
        try store.allow(id, Access.everyone, Access(see: .nothing, trust: .ask))
        XCTAssertEqual(store.access(id, "other"), Access(see: .nothing, trust: .ask))
        XCTAssertEqual(store.access(id, "tester"), Access(see: .text, trust: .ask))
    }

    /// The person says stop while the model's edit is on its way: it isn't written.
    func testStoppedInTheMiddleOfAnEdit() async throws {
        let id = try await project(Access()), call = try await connect(), short = String(id.uuidString.prefix(8)), store = store!
        for (tool, args) in [("edit", ["job": "x", "title": "x", "edits": [["do": "volume", "clip": "c1", "to": 0]]]), ("versions", ["keep": "x"])] as [(String, [String: Any])] {
            for a in [Access(see: .nothing, trust: .direct), Access(see: .frames, trust: .ask)] {
                try store.allow(id, "tester", Access(see: .frames, trust: .direct))
                let was = try await store.copy(id).rev
                var going: Task<(text: String, image: Data?, error: Bool), Error>!
                _ = try await store.session(id) { _ in
                    going = Task { try await call(tool, args.merging(["project": short]) { x, _ in x }) }
                    // (it has looked at what it may do and waits for the project now)
                    try await Task.sleep(for: .milliseconds(300))
                    try store.allow(id, "tester", a)
                }
                let r = try await going.value, now = try await store.copy(id)
                XCTAssertTrue(r.error && r.text.contains("the person has just changed"), "\(tool): \(r.text)")
                XCTAssertEqual(now.rev, was)
                XCTAssertEqual(now.project.clips[0].volume, 1)
                XCTAssertFalse(now.versions.contains { $0.name == "x" })
            }
        }
    }

    /// A project nobody said anything about: the model edits in it by itself, the job is one step back, a version is kept.
    func testAModelEditsByItself() async throws {
        let id = try await project(Access()), call = try await connect(), short = String(id.uuidString.prefix(8)), job = "Sestřih"
        _ = try await call("look", ["project": short])
        var r = try await call("edit", ["project": short, "job": job, "title": "Bez ehm", "edits": [["do": "cut_words", "src": "A1", "from": 2, "to": 2]]])
        XCTAssertFalse(r.error, r.text)
        XCTAssertTrue(r.text.hasPrefix("done, revision 2, 6.04 s"), r.text)
        XCTAssertFalse(r.text.contains("ehm"), r.text)
        r = try await call("edit", ["project": short, "job": job, "title": "Potichu", "edits": [["do": "volume", "clip": "all", "to": 0.5], ["do": "split", "clip": "c1", "at": 0.5, "as": "x"], ["do": "off", "clip": "x"]]])
        XCTAssertTrue(r.text.contains("revision 3") && r.text.contains("x is c3"), r.text)
        XCTAssertEqual(try store.find(short).clips.map(\.volume), [0.5, 0.5, 0.5])
        // the person touches a clip meanwhile: that one stays as they left it
        try await store.session(id) { d in try d.perform([.volume(clip: d.project.clips[0].id, to: 0.9)], what: "ruka") }
        r = try await call("edit", ["project": short, "job": job, "title": "Ticho", "edits": [["do": "volume", "clip": ["c1", "c2"], "to": 0]]])
        XCTAssertTrue(r.text.contains("left out: volume of c1 to 0.00: changed since revision 3: ruka"), r.text)
        XCTAssertEqual(try store.find(short).clips.map(\.volume), [0.9, 0.5, 0])
        r = try await call("edit", ["project": short, "job": job, "title": "Ticho", "edits": [["do": "volume", "clip": "c1", "to": 50]]])
        XCTAssertTrue(r.error && r.text.hasPrefix("nothing was done. edit 1: the volume"), r.text)
        r = try await call("versions", ["project": short])
        XCTAssertTrue(r.text.hasPrefix("v1") && r.text.hasSuffix("before: Sestřih"), r.text)
        XCTAssertEqual(try store.find(short).clips.count, 3)
        let run = { (a: [String]) in try await BombocutTool.run(a, store: self.store, person: true) }
        _ = try await run(["undo", short])
        _ = try await run(["undo", short])
        let back = try await run(["undo", short])
        XCTAssertTrue(back.hasPrefix("taken back: Sestřih"), back)
        XCTAssertEqual(try store.find(short).duration, 8, accuracy: 0.001)
        // and forward again through the version kept by hand, from another process
        _ = try await run(["edit", short, #"{"do":"volume","clip":"c1","to":0.2}"#])
        _ = try await DocStore(root: store.root).session(id) { $0.keep("po ruce") }
        r = try await call("versions", ["project": short, "back": "v1"])
        XCTAssertEqual(try store.find(short).clips[0].volume, 1, r.text)
        r = try await call("versions", ["project": short, "back": "v2"])
        XCTAssertEqual(try store.find(short).clips[0].volume, 0.2, r.text)
    }

    func testAVersionOfItsOwn() async throws {
        let id = try await project(Access(see: .text, trust: .version)), call = try await connect(), short = String(id.uuidString.prefix(8))
        let r = try await call("edit", ["project": short, "base": 1, "title": "Sestřih", "edits": [["do": "cut", "src": "A1", "from": 2.2, "to": 2.9, "why": "Ticho."]]])
        XCTAssertFalse(r.error, r.text)
        let versions = store.projects().filter { $0.name == "Zkouška (tester)" }
        XCTAssertEqual(versions.count, 1)
        XCTAssertEqual(versions[0].duration, 7.3, accuracy: 0.001)
        let original = try store.find(short)
        XCTAssertEqual(original.duration, 8)
        let v = String(versions[0].id.uuidString.prefix(8))
        let more = try await call("edit", ["project": v, "base": 2, "title": "Hlasitost", "edits": [["do": "volume", "clip": "c1", "to": 0.5, "why": "Tišeji."]]])
        XCTAssertTrue(more.text.contains("done, revision 3"), more.text)
        let back = try await call("undo", ["project": v])
        XCTAssertFalse(back.error, back.text)
        XCTAssertEqual(try store.find(v).clips.map(\.volume), [1, 1])
    }

    /// The person changed their mind: a version never knows more, or does more by itself, than they allow now.
    func testAVersionFollowsThePermissions() async throws {
        let id = try await project(Access(see: .text, trust: .version)), call = try await connect(), short = String(id.uuidString.prefix(8))
        _ = try await call("edit", ["project": short, "base": 1, "title": "Sestřih", "edits": [["do": "cut", "src": "A1", "from": 2.2, "to": 2.9, "why": "Ticho."]]])
        let v = try XCTUnwrap(store.projects().first { $0.name == "Zkouška (tester)" }), name = String(v.id.uuidString.prefix(8))
        XCTAssertEqual(store.access(v.id, "tester"), Access(see: .text, trust: .version))
        XCTAssertEqual(store.access(v.id, "other"), store.access(id, "other"))
        try store.allow(v.id, "tester", Access(see: .frames, trust: .ask))
        XCTAssertEqual(store.access(v.id, "tester"), Access(see: .text, trust: .ask))
        let r = try await call("edit", ["project": name, "base": 2, "title": "x", "edits": [["do": "delete", "clip": "c2", "why": "x"]]])
        XCTAssertTrue(r.text.contains("They wait for the person"), r.text)
        XCTAssertEqual(try store.find(name).clips.count, 2)
        try store.allow(id, "tester", Access(see: .nothing, trust: .version))
        let words = try await call("words", ["project": name, "src": "A1"])
        XCTAssertTrue(words.error && !words.text.contains("ahoj"), words.text)
    }

    /// Only silence the app measured itself goes by itself. A word, or a cut the model only calls silence, waits.
    func testClearMeansMeasuredSilence() async throws {
        let id = try await project(Access(see: .text, trust: .clear)), call = try await connect(), short = String(id.uuidString.prefix(8))
        let words = try await call("words", ["project": short, "src": "A1"])
        XCTAssertTrue(words.text.contains("silence that can go: 2.15-2.90, 5.15-5.90"), words.text)
        let r = try await call("edit", ["project": short, "base": 1, "title": "Ticho", "edits": [
            ["do": "cut", "src": "A1", "from": 2.15, "to": 2.9, "why": "Ticho."], ["do": "cut", "src": "A1", "from": 4.9, "to": 5.9, "why": "Prý ticho."],
            ["do": "cut_words", "src": "A1", "from": 2, "to": 2, "why": "Vycpávka."]]])
        // the third overlaps the first, so it is in the way: take it out and try again
        XCTAssertTrue(r.text.contains("done at once as measured silence: e1,"), r.text)
        XCTAssertEqual(try store.find(short).duration, 7.25, accuracy: 0.001)
        let back = try await call("undo", ["project": short])
        XCTAssertFalse(back.error, back.text)
        XCTAssertEqual(try store.find(short).duration, 8, accuracy: 0.001)
    }

    func testBadCallsGetAReason() async throws {
        let id = try await project(Access(see: .frames, trust: .ask)), call = try await connect(), short = String(id.uuidString.prefix(8))
        for (edits, says) in [([["do": "fly", "why": "x"]], "there is no edit \"fly\""), ([["do": "delete", "clip": "c1"]], "\"why\" is missing"), ([["do": "delete", "clip": "c9", "why": "x"]], "there is no c9"),
                              ([["do": "cut_words", "src": "A1", "from": 4, "to": 9, "why": "x"]], "A1 has words 1 to 5"), ([["do": "volume", "clip": "c1", "to": true, "why": "x"]], "has to be a number"),
                              ([["do": "volume", "clip": "c1", "to": 1e300, "why": "x"]], "the volume goes from"), ([["do": "cut_words", "src": "A1", "from": 1e30, "to": 2, "why": "x"]], "word number"),
                              ([["do": "cut", "src": "../../etc/passwd", "from": 0, "to": 1, "why": "x"]], "there is no footage")] as [([[String: Any]], String)] {
            let r = try await call("propose", ["project": short, "base": 1, "title": "x", "edits": edits])
            XCTAssertTrue(r.error && r.text.contains(says), r.text)
        }
        for (tool, args) in [("propose", ["edits": "x"]), ("frames", ["at": []]), ("frames", ["at": Array(repeating: 1, count: 21)]), ("look", ["proposal": "p9"]), ("look", ["project": "nic"])] as [(String, [String: Any])] {
            let r = try await call(tool, ["project": short].merging(args) { _, b in b })
            XCTAssertTrue(r.error, tool)
        }
        XCTAssertEqual(try store.find(short).duration, 8)
    }

    // MARK: Saving

    func testEverythingComesBackFromDisk() async throws {
        let id = try await project(Access()), url = Paths.projects.appendingPathComponent(id.uuidString + ".json")
        let file = try Data(contentsOf: url)
        // looking doesn't rewrite the project's file
        _ = try await store.session(id) { $0.rev }
        XCTAssertEqual(try Data(contentsOf: url), file)
        let m = try await Self.movie()
        try await store.session(id) { d in
            try d.perform([.cut(media: m, from: 2.2, to: 2.9)], what: "ticho")
            _ = try d.propose("x", base: d.rev, [("proč", .cut(media: m, from: 5.2, to: 5.9))], by: .model("m"))
            try d.lock(m, 3, 4, why: "vtip")
        }
        // the iPhone's own way of reading sees the edit
        XCTAssertEqual(ProjectStore().projects.first { $0.id == id }?.duration ?? 0, 7.3, accuracy: 0.001)
        // another process: the same names, proposal, lock, and undo to the first state
        let other = DocStore(root: store.root)
        try await other.session(id) { d in
            XCTAssertEqual(d.rev, 2)
            XCTAssertEqual(d.locks.map(\.why), ["vtip"])
            XCTAssertEqual(d.project.clips.map { d.name($0.id) }, ["c1", "c2"])
            try d.accept("p1")
            try d.undo()
            try d.undo()
            XCTAssertEqual(d.project.duration, 8)
        }
        // a failed session leaves everything as it was
        let was = try Data(contentsOf: url)
        do { try await store.session(id) { d in try d.perform([.cut(media: m, from: 6.5, to: 7)], what: "x"); throw EditError("ne") } } catch {}
        XCTAssertEqual(try Data(contentsOf: url), was)
    }

    func testThePhoneChangedItMeanwhile() async throws {
        let id = try await project(Access()), url = Paths.projects.appendingPathComponent(id.uuidString + ".json"), m = try await Self.movie()
        try await store.session(id) { d in try d.perform([.cut(media: m, from: 2.2, to: 2.9)], what: "ticho") }
        var p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
        p.clips[0].volume = 0.3
        p.modified = Date()
        try JSONEncoder().encode(p).write(to: url)
        try await store.session(id) { d in
            XCTAssertEqual(d.log.last?.who, .elsewhere)
            XCTAssertEqual(d.project.clips[0].volume, 0.3)
            try d.undo()
            XCTAssertEqual(d.project.clips[0].volume, 1)
            XCTAssertEqual(d.project.clips.count, 2)
        }
    }

    /// The step back over a change from the phone is still there in the next session, and the one after.
    func testThePhonesChangeKeepsTheWayBack() async throws {
        let id = try await project(Access()), url = Paths.projects.appendingPathComponent(id.uuidString + ".json"), m = try await Self.movie()
        try await store.session(id) { d in try d.perform([.cut(media: m, from: 2.2, to: 2.9)], what: "ticho") }
        var p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
        p.clips[0].volume = 0.3
        p.modified = Date()
        try JSONEncoder().encode(p).write(to: url)
        for _ in 0..<2 { _ = try await store.session(id) { XCTAssertEqual($0.undoStack.count, 2) } }
        try await store.session(id) { d in try d.undo(); try d.undo() }
        XCTAssertEqual(try store.find("Zkouška").duration, 8, accuracy: 0.001)
    }

    /// The app died after writing an undo and before writing the project: the undo isn't lost, and the file is mended.
    func testDyingInAnUndo() async throws {
        let id = try await project(Access()), url = Paths.projects.appendingPathComponent(id.uuidString + ".json"), m = try await Self.movie()
        try await store.session(id) { d in try d.accept(try d.propose("t", base: 1, [("a", .cut(media: m, from: 2.2, to: 2.9))], by: .model("m")).id) }
        let edited = try Data(contentsOf: url)
        try await store.session(id) { d in try d.undo() }
        try edited.write(to: url)
        try await store.session(id) { d in
            XCTAssertEqual(d.project.duration, 8, accuracy: 0.001)
            XCTAssertEqual(d.log.map(\.who), [.person, .person])
        }
        XCTAssertEqual(try store.find("Zkouška").duration, 8, accuracy: 0.001)
    }

    /// The app died after writing the edit and before writing the project: the edit isn't lost.
    func testDyingHalfway() async throws {
        let id = try await project(Access()), url = Paths.projects.appendingPathComponent(id.uuidString + ".json"), m = try await Self.movie()
        _ = try await store.session(id) { $0.rev }
        let before = try Data(contentsOf: url)
        try await store.session(id) { d in try d.perform([.cut(media: m, from: 2.2, to: 2.9)], what: "ticho") }
        try before.write(to: url)
        try await store.session(id) { d in
            XCTAssertEqual(d.project.clips.count, 2)
            XCTAssertEqual(d.log.map(\.who), [.person])
            try d.perform([.cut(media: m, from: 5.2, to: 5.9)], what: "dál")
        }
        XCTAssertEqual(try store.find("Zkouška").clips.count, 3)
        // and a history that can't be read stops everything instead of starting over
        try Data("{}".utf8).write(to: store.root.appendingPathComponent(id.uuidString).appendingPathComponent("state.json"))
        do { _ = try await store.session(id) { $0.rev }; XCTFail("opened") } catch { XCTAssertEqual((error as? EditError)?.text.contains("can't be read"), true) }
    }

    func testTwoAtOnceWait() async throws {
        let id = try await project(Access()), m = try await Self.movie(), a = store!, b = DocStore(root: store.root)
        async let x: Void = a.session(id) { d in try await Task.sleep(for: .milliseconds(200)); try d.perform([.cut(media: m, from: 2.2, to: 2.9)], what: "a") }
        async let y: Void = b.session(id) { d in try await Task.sleep(for: .milliseconds(50)); try d.perform([.cut(media: m, from: 5.2, to: 5.9)], what: "b") }
        _ = try await (x, y)
        XCTAssertEqual(try store.find("Zkouška").duration, 6.6, accuracy: 0.001)
    }

    // MARK: The person's commands

    func testTheCommandLine() async throws {
        let id = try await project(Access()), short = String(id.uuidString.prefix(8))
        func run(_ a: String..., person: Bool = true) async throws -> String { try await BombocutTool.run(a, store: store, person: person) }
        for a in [["accept", short, "p1"], ["allow", short, "tester", "see=frames"], ["reject", short, "p1"], ["lock", short, "A1", "0", "1", "x"], ["unlock", short, "k1"]] {
            do { _ = try await BombocutTool.run(a, store: store, person: false); XCTFail("\(a)") } catch { XCTAssertEqual((error as? EditError)?.text, "only the person can do this, in a terminal window") }
        }
        var out = try await run("allow", short, "tester", "see=text", "edits=ask")
        XCTAssertEqual(store.access(id, "tester"), Access(see: .text, trust: .ask))
        let call = try await connect()
        _ = try await call("propose", ["project": short, "base": 1, "title": "Ticho", "edits": [["do": "cut", "src": "A1", "from": 2.2, "to": 2.9, "why": "Ticho."], ["do": "cut", "src": "A1", "from": 5.2, "to": 5.9, "why": "Ticho."]]])
        out = try await run("accept", short, "p1", "e2")
        XCTAssertEqual(out, "accepted e2, revision 2, 7.30 s")
        out = try await run("edit", short, #"{"do":"volume","clip":"c1","to":0.5}"#)
        XCTAssertEqual(out, "revision 3, 7.30 s")
        out = try await run("log", short)
        XCTAssertTrue(out.contains("revision 2, the person: Ticho (1 of 2)"), out)
        out = try await run("undo", short)
        XCTAssertTrue(out.hasPrefix("taken back: volume of c1 to 0.50"), out)
        // the model reads what happened meanwhile
        let since = try await call("look", ["project": short, "since": 1])
        XCTAssertTrue(since.text.contains("(taken back)"), since.text)
        // a program that runs the same command is a model, and does what the project allows it
        out = try await run("edit", short, #"{"do":"volume","clip":"c1","to":0.4}"#, "--job", "Zvuk", person: false)
        XCTAssertTrue(out.hasPrefix("done, revision 5"), out)
        XCTAssertEqual(try store.find(short).clips[0].volume, 0.4)
        out = try await run("undo", short, person: false)
        XCTAssertTrue(out.hasPrefix("taken back: 1 edits"), out)
        _ = try await run("allow", short, "all", "edits=ask")
        do { _ = try await run("edit", short, #"{"do":"volume","clip":"c1","to":0.4}"#, person: false); XCTFail("no why") } catch { XCTAssertTrue((error as? EditError)?.text.contains("\"why\" is missing") == true) }
        out = try await run("edit", short, #"{"do":"volume","clip":"c1","to":0.4,"why":"Moc nahlas."}"#, person: false)
        XCTAssertTrue(out.contains("They wait for the person"), out)
    }
}
