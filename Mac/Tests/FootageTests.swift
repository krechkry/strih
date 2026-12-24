import AVFoundation
import Vision
import XCTest
@testable import Bombocut

/// A folder of footage: what the app says about it, projects made from it, and the edits that need to know it (beats,
/// captions, mix), up to the finished file. Everything is made here, nothing filmed.
@MainActor
final class FootageTests: XCTestCase {
    private var folder: URL!, store: DocStore!

    override func setUp() async throws {
        Footage.transcribes = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("footage-" + UUID().uuidString, isDirectory: true)
        store = DocStore(root: folder.appendingPathComponent("edits-" + UUID().uuidString))
        for u in Folders.children(of: Paths.projects) { try? FileManager.default.removeItem(at: u) }
        folder = folder.appendingPathComponent("Klub", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("hudba"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Paths.mediaURL(try await AssistantTests.movie()), to: folder.appendingPathComponent("C0001.mov"))
    }

    /// The same noise every time.
    private struct Dice: RandomNumberGenerator {
        var s: UInt64 = 7
        mutating func next() -> UInt64 {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Drums at 120 BPM, the first bar line at 0.5 s.
    private func song(_ bars: Int = 12) throws -> URL {
        let url = folder.appendingPathComponent("hudba/bicí.wav"), rate = 44100.0, n = Int(rate * (Double(bars) * 2 + 1))
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        buf.frameLength = AVAudioFrameCount(n)
        let x = buf.floatChannelData![0]
        for i in 0..<n { x[i] = 0 }
        var dice = Dice()
        for b in 0..<bars * 4 {
            let at = Int((0.5 + Double(b) * 0.5) * rate)
            for i in 0..<Int(0.2 * rate) where at + i < n {
                let t = Double(i) / rate, e = exp(-t * 18)
                x[at + i] += Float(sin(2 * .pi * (50 * t + 3 * (1 - exp(-t * 30)))) * e * 0.7)
                if b % 2 == 1 { x[at + i] += Float.random(in: -0.35...0.35, using: &dice) * Float(exp(-t * 25)) }
                if b % 4 == 0 { x[at + i] += Float(sin(2 * .pi * 880 * t) * exp(-t * 8) * 0.25) }
            }
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buf)
        return url
    }

    private func edit(_ doc: ProjectDoc, _ list: [[String: Any]]) async throws -> (ProjectDoc, EditInput) {
        var d = doc
        let i = try await EditInput.read(list, d, why: false)
        try d.perform(i.steps.map(\.command), what: "x", loose: Set(i.steps.indices.filter { i.steps[$0].loose }))
        return (d, i)
    }

    // MARK: Measuring

    func testAFolderIsMeasuredOnceAndOnlyRead() async throws {
        let made = folder.appendingPathComponent("BOMBOCUT", isDirectory: true)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder.appendingPathComponent("C0001.mov"), to: made.appendingPathComponent("hotovo.mov"))
        try "Krátký střih".write(to: folder.appendingPathComponent("zadání.txt"), atomically: true, encoding: .utf8)
        let was = try Data(contentsOf: folder.appendingPathComponent("C0001.mov"))
        let found = try await Footage.look(at: folder)
        XCTAssertEqual(found.map(\.file.name), ["C0001.mov"])
        let f = found[0].file
        XCTAssertEqual(f.length, 8, accuracy: 0.05)
        XCTAssertEqual([f.width, f.height], [180, 320])
        XCTAssertEqual(f.fps, 25, accuracy: 0.1)
        XCTAssertTrue(f.hasSound)
        XCTAssertNil(f.log)
        XCTAssertEqual(f.people, 0)
        XCTAssertGreaterThan(f.moments.count, 25)
        // the green second is brighter than the blue one
        XCTAssertGreaterThan(f.moments.first { $0.at > 1.2 }!.light, f.moments.first { $0.at > 2.2 }!.light)
        XCTAssertEqual(Footage.others(in: folder).notes.map(\.text), ["Krátký střih"])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("C0001.mov")), was)
        // known by what is in it, wherever it lies
        // (the same file under another name is the same footage)
        XCTAssertEqual(Footage.known(f.key).map { var k = $0; k.name = f.name; return k }, f)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("C0001.mov"), to: folder.appendingPathComponent("jinak.mov"))
        XCTAssertEqual(try Footage.key(folder.appendingPathComponent("jinak.mov")), f.key)
    }

    func testSoundsThatStandOut() {
        func w(_ t: Double, _ s: [String: Double]) -> Listening.Window { .init(from: t, to: t + 1, sure: s) }
        var levels = [Float](repeating: -60, count: 600)
        for k in 230..<270 { levels[k] = -12 }
        let e = Listening.events([w(0, ["wind": 0.9]), w(1.5, ["shout": 0.5]), w(2, ["yell": 0.8]), w(2.25, ["shout": 0.45, "laughter": 0.2]), w(4, ["laughter": 0.7])], levels)
        XCTAssertEqual(e.map(\.name), ["shout", "laughter"])
        XCTAssertEqual(e[0].sure, 0.8)
        // pulled in to where it is loud
        XCTAssertEqual(e[0].from, 2.25, accuracy: 0.02)
        XCTAssertEqual(e[0].to, 2.8, accuracy: 0.02)
    }

    func testGoodPartsAndTalking() {
        func m(_ t: Double, sharp: Double = 5, shake: Double = 0.2, face: Double = 0, mouth: Double = 0) -> FootageFile.Moment {
            .init(at: t, light: 0.4, sharp: sharp, shake: shake, pan: 0, move: 0.2, face: face, front: face > 0, mouth: mouth, faces: face > 0 ? 1 : 0)
        }
        // blurred for the first two seconds, then a jerk at 5 s
        let list = (0..<40).map { k in m(Double(k) / 4, sharp: k < 8 ? 1 : 5, shake: k == 20 ? 6 : 0.2) }
        let g = Watching.good(list, length: 10)
        XCTAssertFalse(g.isEmpty)
        XCTAssertTrue(g.allSatisfy { $0.from >= 2 && !($0.from < 5.2 && $0.to > 5.01) }, "\(g)")
        let words = [Spoken.Word(text: "Ahoj", from: 1, to: 1.4), Spoken.Word(text: "všichni", from: 1.5, to: 2.2)]
        XCTAssertEqual(Watching.talk((0..<16).map { m(Double($0) / 4, face: 0.3, mouth: $0 % 2 == 0 ? 0.02 : 0.1) }, words), [.init(from: 1, to: 2.2)])
        XCTAssertEqual(Watching.talk((0..<16).map { m(Double($0) / 4, face: 0.3, mouth: 0.02) }, words), [], "the mouth doesn't move, someone else talks")
        XCTAssertEqual(Watching.talk((0..<16).map { m(Double($0) / 4) }, words), [])
    }

    /// The camera is set up, goes slowly in, jerks, and is turned to the side. Only the even parts are for use.
    func testSteadyPartsAndWhatTheCameraDoes() {
        var shaken = Dice()
        func shot(_ a: Double, _ b: Double, sharp: Double = 6, _ way: (inout Moving.Step) -> Void) -> [Moving.Step] {
            stride(from: a, to: b, by: 0.1).map { t in var s = Moving.Step(at: t, sharp: sharp); way(&s); return s }
        }
        let steps = shot(0, 2) { $0.x = Double.random(in: -8...8, using: &shaken); $0.y = Double.random(in: -8...8, using: &shaken) }
            + shot(2, 8) { $0.zoom = 1.5; $0.x = 0.1 }
            + shot(8, 9) { $0.x = 25 }
            + shot(9, 14) { $0.x = 1.6; $0.depth = 2.5 }
        let p = Moving.passes(steps, length: 14)
        XCTAssertEqual(p.map(\.move), [.forward, .around], "\(p)")
        XCTAssertEqual(p[0].from, 2.3, accuracy: 0.5)
        XCTAssertEqual(p[0].to, 7.5, accuracy: 0.6)
        XCTAssertGreaterThan(p[1].from, 9)
        XCTAssertEqual(p[1].to, 14, accuracy: 0.01)
        XCTAssertTrue(p.allSatisfy { (1...100).contains($0.score) })
        // up to four seconds of it, not its very beginning or end
        let use = Moving.best(p[0])
        XCTAssertEqual(use.to - use.from, min(4, p[0].to - p[0].from - 0.8), accuracy: 0.2)
        XCTAssertTrue(use.from > p[0].from && use.to < p[0].to)
        let short = Moving.best(.init(from: 1, to: 3, move: .still, score: 90))
        XCTAssertTrue(short.from > 1 && short.to < 3 && short.to - short.from > 1.5)

        XCTAssertEqual(Moving.move(shot(0, 3) { $0.x = 0.05 }), .still)
        XCTAssertEqual(Moving.move(shot(0, 3) { $0.zoom = -1 }), .back)
        XCTAssertEqual(Moving.move(shot(0, 3) { $0.x = -2; $0.depth = 0.2 }), .pan)
        XCTAssertEqual(Moving.move(shot(0, 3) { $0.y = 2 }), .tilt)
        // out of focus from the sixth second on
        let blurred = Moving.passes(shot(0, 6) { _ in } + shot(6, 10, sharp: 3) { _ in }, length: 10)
        XCTAssertEqual(blurred.count, 1)
        XCTAssertLessThanOrEqual(blurred[0].to, 6.1)
        XCTAssertEqual(Moving.passes([], length: 0), [])
    }

    /// Vision itself, without our sums: a shifted picture has to give some flow.
    private static func canFlow(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        let ask = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: b)
        ask.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        guard (try? VNImageRequestHandler(cvPixelBuffer: a).perform([ask])) != nil, let f = ask.results?.first?.pixelBuffer else { return false }
        CVPixelBufferLockBaseAddress(f, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(f, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(f)?.assumingMemoryBound(to: Float.self) else { return false }
        let n = CVPixelBufferGetBytesPerRow(f) / 4 * CVPixelBufferGetHeight(f)
        return stride(from: 0, to: n, by: 7).contains { abs(p[$0]) > 0.01 }
    }

    /// A real picture that gets bigger and one that goes to the side.
    func testTheFlowBetweenTwoPictures() throws {
        func picture(_ scale: Double, _ dx: Double) throws -> CVPixelBuffer {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, 256, 144, kCVPixelFormatType_OneComponent8, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
            let p = try XCTUnwrap(b)
            CVPixelBufferLockBaseAddress(p, [])
            defer { CVPixelBufferUnlockBaseAddress(p, []) }
            let c = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(p), width: 256, height: 144, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(p), space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            c.setFillColor(gray: 0.3, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 256, height: 144))
            c.translateBy(x: 128 + dx, y: 72)
            c.scaleBy(x: scale, y: scale)
            var dice = Dice()
            for _ in 0..<160 {
                c.setFillColor(gray: .random(in: 0...1, using: &dice), alpha: 1)
                let s = Double.random(in: 8...26, using: &dice)
                c.fill(CGRect(x: .random(in: -160...140, using: &dice), y: .random(in: -100...80, using: &dice), width: s, height: s))
            }
            return p
        }
        let first = try picture(1, 0)
        try XCTSkipUnless(Self.canFlow(first, try picture(1, 2.56)), "Vision measures no flow on this machine (the virtual ones in CI)")
        let nearer = Moving.step(from: first, to: try picture(1.02, 0), at: 1, after: 0.1, sharp: 5)
        XCTAssertGreaterThan(nearer.zoom, 2)
        XCTAssertLessThan(abs(nearer.x), nearer.zoom)
        let aside = Moving.step(from: first, to: try picture(1, 2.56), at: 1, after: 0.1, sharp: 5)
        // (10 % of the width a second; the flow reads a small shift lower than it is, the borders are set for that)
        XCTAssertTrue((4...13).contains(abs(aside.x)), "\(aside)")
        XCTAssertLessThan(abs(aside.zoom), 1.5)
        XCTAssertLessThan(abs(Moving.step(from: first, to: first, at: 1, after: 0.1, sharp: 5).x), 0.3)
    }

    /// A folder of links to footage on another disk: nothing is written there, nothing is copied, and the video goes
    /// where it is told to.
    func testFootageThatStaysOnItsDisk() async throws {
        let disk = folder.deletingLastPathComponent().appendingPathComponent("Disk", isDirectory: true), out = folder.deletingLastPathComponent().appendingPathComponent("Ven", isDirectory: true)
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        let real = disk.appendingPathComponent("C0002.mov"), here = folder.appendingPathComponent("C0001.mov")
        try FileManager.default.moveItem(at: here, to: real)
        try FileManager.default.createSymbolicLink(at: here, withDestinationURL: real)
        let found = try await Footage.look(at: folder)
        XCTAssertEqual(found.map(\.file.name), ["C0002.mov"])
        let name = Footage.media(real, key: found[0].file.key), inside = Paths.mediaURL(name)
        try? FileManager.default.removeItem(at: inside)
        defer { try? FileManager.default.removeItem(at: inside) }

        let doc = try Footage.start(["Z disku"], from: folder, found, canvas: Canvas(), link: true, results: out, in: store)[0]
        XCTAssertTrue(doc.linked)
        let (d, _) = try await edit(doc, [["do": "insert", "src": "A1", "from": 1.0, "to": 3.0, "after": "start"]])
        XCTAssertEqual(URL(fileURLWithPath: try FileManager.default.destinationOfSymbolicLink(atPath: inside.path)).resolvingSymlinksInPath().path, real.resolvingSymlinksInPath().path)
        // both survive a save, and a project saved before these were there opens too
        let back = try JSONDecoder().decode(ProjectDoc.self, from: JSONEncoder().encode(d))
        XCTAssertTrue(back.linked)
        XCTAssertEqual(back.results, out.standardizedFileURL.path)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as? [String: Any])
        old["linked"] = nil
        old["results"] = nil
        let older = try JSONDecoder().decode(ProjectDoc.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertFalse(older.linked)
        XCTAssertNil(older.results)

        let made = try await Delivery.export(d, .preview)
        XCTAssertEqual(made.url.deletingLastPathComponent().path, out.standardizedFileURL.path)
        let long = try await AVURLAsset(url: made.url).load(.duration).seconds
        XCTAssertEqual(long, 2, accuracy: 0.1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: disk.path), ["C0002.mov"])

        // the disk is somewhere else now: the link that leads nowhere makes room for a new one
        let moved = folder.deletingLastPathComponent().appendingPathComponent("C0002.mov")
        try FileManager.default.moveItem(at: real, to: moved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inside.path))
        try await Footage.copyIn(moved, key: found[0].file.key, link: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path))
    }

    /// Whatever its length, it fits into 30 MB, or it says it can't.
    func testHowBigAPictureFitsAPhone() throws {
        let wide = Canvas(ratioW: 16, ratioH: 9)
        for (seconds, side) in [(20.0, 720), (180, 720), (300, 540), (500, 360)] {
            let f = try Delivery.fit(seconds, shape: wide, fps: 30)
            XCTAssertEqual(f.side, side, "\(seconds)")
            XCTAssertLessThan((f.mbps + 0.192) * seconds / 8, 29)
        }
        XCTAssertThrowsError(try Delivery.fit(3600, shape: wide, fps: 30))
    }

    /// Two people side by side: the crop goes to the one whose mouth moves, never past the edge of the picture.
    func testAWidePictureFollowsWhoTalks() {
        var f = FootageFile(key: "k", name: "rozhovor.mp4")
        (f.width, f.height, f.length) = (1920, 1080, 20)
        f.moments = (0..<80).map { k in
            var m = FootageFile.Moment(at: Double(k) / 4, light: 0.4, sharp: 5, shake: 0, pan: 0, move: 0.1)
            let left = k < 40
            m.who = [.init(x: 0.3, y: 0.4, size: 0.3, mouth: left && k % 2 == 0 ? 0.12 : 0.02), .init(x: 0.95, y: 0.4, size: 0.35, mouth: !left && k % 2 == 0 ? 0.12 : 0.02)]
            return m
        }
        XCTAssertEqual(f.speaker(0, 9), 0.3)
        XCTAssertEqual(f.speaker(11, 19), 0.95)
        let wide = 16.0 / 9 / (9.0 / 16)
        XCTAssertEqual(EditInput.onSpeaker(f, 0, 9, zoom: 1, canvas: 9.0 / 16)!, 0.2 * wide, accuracy: 0.001)
        XCTAssertEqual(EditInput.onSpeaker(f, 11, 19, zoom: 1, canvas: 9.0 / 16)!, -(wide - 1) / 2, accuracy: 0.001)
        f.moments = f.moments.map { var m = $0; m.who = nil; return m }
        XCTAssertNil(f.speaker(0, 9))
    }

    func testBarsOfASong() {
        let s = FootageFile.Song(bpm: 120, bar: 4.5, beats: 4, sure: 1, bars: [-12, -12, -12, -1, 0, 0, -1, 0, 0, -1], firstBar: 0.5)
        XCTAssertEqual(s.lift, [6.5])
        XCTAssertEqual(s.times(from: 0, to: 3, every: 2), [0.5, 1.5, 2.5])
    }

    // MARK: Projects from a folder

    /// A project shared from the iPhone brings its LUT and the look of its captions, called like the file.
    func testLooksFromASharedProject() async throws {
        let name = "Zkouska \(UUID().uuidString.prefix(6))", cube = FileManager.default.temporaryDirectory.appendingPathComponent("\(name) LUT.cube")
        try ("TITLE \"x\"\nLUT_3D_SIZE 2\n" + ["0 0 0", "1 0 0", "0 1 0", "1 1 0", "0 0 1", "1 0 1", "0 1 1", "1 1 1"].joined(separator: "\n") + "\n").write(to: cube, atomically: true, encoding: .utf8)
        XCTAssertEqual(LUTLibrary.add([cube]), 1)
        let lut = try XCTUnwrap(LUTLibrary.files().first { $0.contains(name) }), there = LUTLibrary.folder.appendingPathComponent(lut)
        defer { try? FileManager.default.removeItem(at: there); try? FileManager.default.removeItem(at: cube) }

        var p = EditTests.doc().project
        for k in p.clips.indices { p.clips[k].filter = LookFilter(id: FilterLibrary.lutID(lut), strength: 1) }
        var style = CaptionTemplate.builtIns[1].style
        style.y = 0.61
        p.captionTracks = [Captions(language: "cs", words: [], cues: [CaptionCue(start: 0, end: 1, text: "Ahoj", words: [])], style: style)]
        _ = try ProjectFile.pack(p, into: folder, name: name, progress: Progress(totalUnitCount: 1))
        try FileManager.default.removeItem(at: there)

        let new = try await Footage.takeLooks(from: folder)
        XCTAssertTrue(new.contains("caption preset \(name)"), "\(new)")
        XCTAssertTrue(new.contains { $0.hasPrefix("LUT ") }, "\(new)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: there.path))
        let mine = TemplateStore.load()
        XCTAssertEqual(mine.first { $0.name == name }?.style.y, 0.61)
        // once is enough
        let again = try await Footage.takeLooks(from: folder)
        XCTAssertEqual(again, [])
        TemplateStore.save(mine.filter { $0.name != name })
    }

    func testAProjectFromAFolderUpToTheFinishedFile() async throws {
        _ = try song()
        let found = try await Footage.look(at: folder)
        XCTAssertEqual(found.map(\.file.kind), [.video, .sound])
        let bpm = try XCTUnwrap(found[1].file.song)
        XCTAssertEqual(bpm.bpm, 120, accuracy: 0.2)
        // (which beat opens the bar is a matter of taste with a song this plain)
        XCTAssertEqual(remainder(bpm.bar, 0.5), 0, accuracy: 0.03)

        let docs = try Footage.start(["Jedna", "Dvě"], from: folder, found, canvas: Canvas(), in: store)
        XCTAssertEqual(docs.map(\.project.name), ["Jedna", "Dvě"])
        XCTAssertEqual(docs[0].spoken.map(\.name), ["A1", "M1"])
        XCTAssertTrue(docs[0].project.clips.isEmpty)

        var (d, i) = try await edit(docs[0], [
            ["do": "insert", "src": "A1", "from": 0.0, "to": 2.0, "after": "start", "as": "první"],
            ["do": "music", "src": "M1", "clip": "první", "at": "end", "from": 4.3],
            ["do": "insert", "src": "A1", "from": 3.1, "beats": 2, "after": "první", "as": "druhý"],
            ["do": "insert", "src": "A1", "from": 6.0, "beats": 4, "after": "druhý"],
        ])
        // the song starts on its bar line, so the cuts are where the beats are, and it ends with the video
        let p = d.project, s = p.audio[0]
        XCTAssertEqual(abs(remainder(s.inPoint - bpm.bar, 2)), 0, accuracy: 0.01)
        XCTAssertEqual(s.inPoint, 4.3, accuracy: 1.01)
        XCTAssertEqual(p.clips.map(\.duration)[1], 1, accuracy: 0.03)
        XCTAssertEqual(p.clips.map(\.duration)[2], 2, accuracy: 0.03)
        XCTAssertEqual(s.end, p.duration, accuracy: 0.001)
        XCTAssertEqual(i.notes.count, 1)
        // the file is in the project's own folder now, once for both projects
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.mediaURL(p.clips[0].mediaFile).path))
        XCTAssertEqual(Set(p.clips.map(\.mediaFile)).count, 1)

        // the goodbye was put in before the shots: they come under the song that begins there, they don't push it to the end
        let (late, _) = try await edit(docs[1], [
            ["do": "insert", "src": "A1", "from": 0.0, "to": 2.0, "after": "start", "as": "úvod"],
            ["do": "insert", "src": "A1", "from": 7.0, "to": 8.0, "after": "úvod", "as": "konec"],
            ["do": "music", "src": "M1", "clip": "úvod", "at": "end", "from": 4.3, "as": "hudba"],
            ["do": "insert", "src": "A1", "from": 3.1, "beats": 2, "after": "úvod", "as": "a"],
            ["do": "insert", "src": "A1", "from": 5.0, "beats": 2, "after": "a"],
        ])
        XCTAssertEqual(late.project.audio[0].start, 2, accuracy: 0.001)
        XCTAssertEqual(late.project.audio[0].end, late.project.duration, accuracy: 0.001)
        // and it can be moved by hand
        let (moved, _) = try await edit(late, [["do": "sound", "sound": "s1", "clip": "c2", "at": "start"]])
        XCTAssertEqual(moved.project.audio[0].start, moved.project.clipStarts[moved.project.clips.firstIndex { moved.name($0.id) == "c2" }!], accuracy: 0.001)

        // off the beat and back on it; the music still ends with the video
        (d, _) = try await edit(d, [["do": "trim", "clip": "c2", "side": "end", "to": 3.77]])
        XCTAssertEqual(d.project.audio[0].end, d.project.duration, accuracy: 0.001)
        (d, _) = try await edit(d, [["do": "to_beat", "clip": ["c2", "c3"]]])
        XCTAssertEqual(d.project.clips[1].duration, 0.5, accuracy: 0.03)
        XCTAssertEqual(d.project.clipStarts[2] + d.project.clips[2].duration - d.project.clipStarts[1], 2.5, accuracy: 0.03)

        (d, _) = try await edit(d, [["do": "volume", "clip": ["c3"], "to": 0], ["do": "mix", "target": "tiktok"]])
        XCTAssertEqual(d.project.autoMix?.settings.target, .tiktok)
        XCTAssertEqual(d.project.clips[2].volume, 0)
        XCTAssertFalse(d.project.mixIsOld)
        (d, i) = try await edit(d, [["do": "trim", "clip": "c1", "side": "end", "to": 1.5]])
        XCTAssertFalse(d.project.mixIsOld, "a change after the mix is mixed again")

        let one = try await Delivery.export(d, .preview), two = try await Delivery.export(d, .preview)
        XCTAssertEqual(one.url.deletingLastPathComponent().path, folder.appendingPathComponent("BOMBOCUT").standardizedFileURL.path)
        XCTAssertEqual([one.url.lastPathComponent, two.url.lastPathComponent], ["Jedna náhled.mp4", "Jedna náhled 2.mp4"])
        // the finished file can be looked at as it is
        let look = folder.appendingPathComponent("hotovo.jpg")
        _ = try await BombocutTool.run(["frames", one.url.path, look.path, "0.5", "2"], store: store, person: false)
        XCTAssertNotNil(NSImage(contentsOf: look))
        try FileManager.default.removeItem(at: look)
        let film = AVURLAsset(url: one.url)
        let long = try await film.load(.duration).seconds, size = try await film.loadTracks(withMediaType: .video)[0].load(.naturalSize)
        XCTAssertEqual(long, d.project.duration, accuracy: 0.1)
        XCTAssertEqual(size, CGSize(width: 720, height: 1280))
        // and one that goes through to a phone
        let small = try await Delivery.export(d, .mobile), codec = try await AVURLAsset(url: small.url).loadTracks(withMediaType: .video)[0].load(.formatDescriptions)[0].mediaSubType
        XCTAssertEqual(small.url.lastPathComponent, "Jedna náhled do mobilu.mp4")
        XCTAssertEqual(codec, .hevc)
        // what was made is not footage
        let after = try await Footage.look(at: folder)
        XCTAssertEqual(after.count, 2)
    }

    /// Title cards are made by the program: a plain picture, a title over all of it, and no condition about footage means them.
    func testTitleCards() async throws {
        let found = try await Footage.look(at: folder), doc = try Footage.start(["Karty"], from: folder, found, canvas: Canvas(ratioW: 16, ratioH: 9), in: store)[0]
        let (d, i) = try await edit(doc, [
            ["do": "card", "text": "Kuchyň", "after": "start", "as": "k"],
            ["do": "insert", "src": "A1", "from": 0.0, "to": 2.0, "after": "k", "as": "z"],
            ["do": "card", "text": "Konec", "length": 1.5, "after": "z", "as": "e"],
            ["do": "text_style", "layer": "k text", "set": ["size": 0.09]],
            ["do": "text_style", "layer": "e text", "like": "k text"],
            ["do": "adjust", "clip": ["night": false], "set": ["contrast": 0.1]],
            ["do": "adjust", "clip": ["night": true], "set": ["contrast": 0.1]],
        ])
        let p = d.project
        XCTAssertEqual(p.clips.map(\.duration), [2.5, 2, 1.5])
        XCTAssertEqual(p.clips.map(\.still), [true, false, true])
        XCTAssertEqual(p.clips[0].mediaFile, p.clips[2].mediaFile)
        XCTAssertEqual(p.clips.map(\.effects.contrast), [0, 0.1, 0], "\(i.notes)")
        XCTAssertEqual(p.overlays.map(\.style.size), [0.09, 0.09])
        XCTAssertEqual(p.overlays.map(\.start), [0, 4.5])
        XCTAssertEqual(p.overlays.map(\.duration), [2.5, 1.5])
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(p.clips[0].mediaFile)))
        let picture = try await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        XCTAssertEqual(Double(picture.width) / Double(picture.height), 16.0 / 9, accuracy: 0.01)
        // a player shows the color that was asked for
        let c = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.draw(picture, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        let px = try XCTUnwrap(c.data).assumingMemoryBound(to: UInt8.self)
        for k in 0..<3 { XCTAssertEqual(Double(px[4 * 32 + 16 + k]), 0x22, accuracy: 2) }
        for bad: [String: Any] in [["color": "red"], ["length": 90], ["length": 0]] {
            do { _ = try await edit(doc, [["do": "card", "after": "start"].merging(bad) { a, _ in a }]); XCTFail("\(bad)") } catch { XCTAssertTrue(error is EditError, "\(error)") }
        }
    }

    /// Names in the lower third: all look the same, a long one gets smaller, none lies over the captions or another name.
    func testNamesUnderPeople() async throws {
        let found = try await Footage.look(at: folder), doc = try Footage.start(["Jména"], from: folder, found, canvas: Canvas(ratioW: 16, ratioH: 9), in: store)[0]
        var (d, i) = try await edit(doc, [
            ["do": "insert", "src": "A1", "from": 0.0, "to": 3.5, "after": "start", "as": "a"],
            ["do": "insert", "src": "A1", "from": 4.0, "to": 6.0, "after": "a", "as": "b"],
            ["do": "card", "length": 3.0, "after": "b", "as": "c"],
            ["do": "lower_third", "name": "Jana Nová", "title": "ředitelka", "clip": "a", "at": 1, "as": "jana"],
            ["do": "lower_third", "name": "Maxmilián Přemysl Nejedlý z Dlouhé Lhoty nad Sázavou", "title": "kuchař", "clip": "c", "at": 0, "as": "max"],
        ])
        func left(_ o: Overlay) -> Double { o.transform.x + 0.5 - LowerThird.room(o.words, o.style, d.project.canvas).w / 2 }
        func top(_ o: Overlay) -> Double { o.transform.y + 0.5 - LowerThird.room(o.words, o.style, d.project.canvas).h / 2 }
        func bottom(_ o: Overlay) -> Double { o.transform.y + 0.5 + LowerThird.room(o.words, o.style, d.project.canvas).h / 2 }
        /// Names and their titles as they come.
        func all() -> [Overlay] { d.project.names.sorted { (d.project.overlays[$0.name].start, $0.name) < (d.project.overlays[$1.name].start, $1.name) }.flatMap { [$0.name, $0.title].compactMap { $0 } }.map { d.project.overlays[$0] } }
        var o = all()
        XCTAssertEqual(o.map(\.words), ["Jana Nová", "ředitelka", "Maxmilián Přemysl Nejedlý z Dlouhé Lhoty nad Sázavou", "kuchař"])
        let (a, c) = (d.name(d.project.clips[0].id), d.name(d.project.clips[2].id))
        // over the cut in the same footage, and gone before somebody else comes
        XCTAssertEqual(o[0].start, 1, accuracy: 0.01)
        XCTAssertEqual(o[0].end, 5.5, accuracy: 0.01)
        XCTAssertEqual(o[2].end, 8.5, accuracy: 0.01)
        XCTAssertEqual(o[1].end, o[0].end, accuracy: 0.001)
        // the same edge and the same lowest line, the title under the name, all of it in the picture
        for x in o { XCTAssertEqual(left(x), 0.065, accuracy: 0.001, x.words) }
        XCTAssertEqual(bottom(o[1]), bottom(o[3]), accuracy: 0.001)
        XCTAssertEqual(bottom(o[0]), top(o[1]), accuracy: 0.001)
        XCTAssertLessThan(o[2].style.size, o[0].style.size)
        XCTAssertLessThan(left(o[2]) + LowerThird.room(o[2].words, o[2].style, d.project.canvas).w, 0.95)
        XCTAssertFalse(o[0].anim.isNone)
        // the place says what is really drawn
        let whole = d.project.canvas.size(shortSide: 1080), drawn = try XCTUnwrap(CaptionRenderer.shared.textImage(o[0].words, style: o[0].style, canvas: whole)).extent.width / whole.width
        XCTAssertEqual(drawn, LowerThird.room(o[0].words, o[0].style, d.project.canvas).w, accuracy: 0.05)

        // one look for all, also for the next one; the long name doesn't make the others small
        (d, i) = try await edit(d, [
            ["do": "name_style", "look": "color", "color": "#0033cc", "scale": 1.1, "y": 0.8],
            ["do": "lower_third", "name": "Petr", "clip": a, "at": 1.0, "side": "right", "as": "petr"],
        ])
        o = all()
        XCTAssertEqual(o.count, 5)
        let petr = try XCTUnwrap(o.first { $0.words == "Petr" })
        o.removeAll { $0.words == "Petr" }
        XCTAssertEqual(o[0].style.size, 0.066, accuracy: 0.0001)
        XCTAssertEqual(petr.style, o[0].style)
        XCTAssertEqual([o[0].anim.inAnim, petr.anim.inAnim], [.slideRight, .slideLeft])
        XCTAssertEqual(o[1].style.boxColor.b, 0.8, accuracy: 0.01)
        XCTAssertEqual(o[1].style.text, .white)
        XCTAssertEqual(bottom(o[1]), 0.8, accuracy: 0.001)
        XCTAssertEqual(left(petr) + LowerThird.room("Petr", petr.style, d.project.canvas).w, 0.935, accuracy: 0.001)

        // other words, the same time and look; a name is deleted with its title
        (d, i) = try await edit(d, [["do": "lower_third", "layer": d.name(o[0].id), "title": "ředitelka školy"]])
        XCTAssertEqual(Set(d.project.overlays.map(\.words)).subtracting(o.map(\.words) + ["Petr"]), ["ředitelka školy"])
        let jana = try XCTUnwrap(d.project.overlays.first { $0.words == "Jana Nová" })
        XCTAssertEqual(jana.start, 1, accuracy: 0.01)
        XCTAssertEqual(jana.end, 5.5, accuracy: 0.01)
        XCTAssertEqual(jana.style, o[0].style)
        XCTAssertTrue(DocText(doc: d).timeline(d.project, captions: false).contains("name \"Jana Nová\""))
        let (gone, _) = try await edit(d, [["do": "delete_layer", "layer": d.name(jana.id)]])
        XCTAssertEqual(gone.project.names.count, 2)
        XCTAssertEqual(gone.project.overlays.count, 3)

        // another shape: still at the edge and in the picture
        (d, i) = try await edit(d, [["do": "canvas", "to": "9:16"]])
        for x in d.project.overlays where x.tag?.side == .left { XCTAssertEqual(left(x), 0.065, accuracy: 0.001, x.words) }
        for x in d.project.overlays where x.tag?.side == .right { XCTAssertEqual(left(x) + LowerThird.room(x.words, x.style, d.project.canvas).w, 0.82, accuracy: 0.001, x.words) }
        for x in d.project.overlays { XCTAssertLessThan(LowerThird.room(x.words, x.style, d.project.canvas).w, 0.87) }

        // captions under them: the names go up
        var p = d.project
        var t = Captions(language: "cs", words: [], cues: [CaptionCue(start: 0, end: 5, text: "co se říká", words: [])], style: CaptionStyle())
        t.style.y = 0.76
        p.captionTracks = [t]
        var dress = LowerThird.dress(.box, for: p.canvas)
        XCTAssertTrue(p.namesAreFree(dress))
        let clear = p.bestSpot(dress) { _ in [] }
        XCTAssertEqual(clear, 0.76 - 0.065 * 9 / 16 * 1.3 / 2 - 0.02, accuracy: 0.002)
        // a face there: they go to the top, unless it is somewhere else across the picture
        XCTAssertLessThan(p.bestSpot(dress) { _ in [CGRect(x: 0.1, y: 0.4, width: 0.5, height: 0.35)] }, 0.3)
        XCTAssertEqual(p.bestSpot(dress) { _ in [CGRect(x: 0.9, y: 0.4, width: 0.1, height: 0.35)] }, clear, accuracy: 0.001)
        dress.bottom = clear
        try p.apply(.nameStyle(dress, side: nil))
        XCTAssertEqual(try XCTUnwrap(p.nameDress).bottom, clear, accuracy: 0.001)
        XCTAssertTrue(p.namesAreFree(try XCTUnwrap(p.nameDress)))
        // where the person put them they stay
        dress.bottom = 0.5
        XCTAssertFalse(p.namesAreFree(dress))
        // a face of the footage on the canvas: a wide picture that fills a tall video
        var q = Project(name: "x")
        q.canvas = Canvas(ratioW: 9, ratioH: 16)
        q.clips = [Clip(mediaFile: "w.mov", sourceDuration: 4)]
        q.clips[0].fill = true
        q.clips[0].transform.x = 0.2
        var wide = FootageFile(key: "w", name: "w")
        (wide.width, wide.height) = (1920, 1080)
        var m = FootageFile.Moment(at: 1, light: 0.5, sharp: 1, shake: 0, pan: 0, move: 0)
        m.who = [.init(x: 0.5, y: 0.3, size: 0.4, mouth: 0)]
        wide.moments = [m]
        let face = try XCTUnwrap(q.faces(during: Overlay(kind: .text("a"), start: 0, duration: 3)) { _ in wide }.first)
        XCTAssertEqual(face.midX, 0.7, accuracy: 0.001)
        XCTAssertEqual(face.midY, 0.3, accuracy: 0.001)
        XCTAssertEqual(face.height, 0.4, accuracy: 0.001)
        XCTAssertEqual(face.width, 0.4 * 0.85 * 16 / 9, accuracy: 0.001)
        // and it is all there after the project is saved
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)).names.count, 3)

        for (bad, why) in [(["name": "Eva", "clip": a, "at": 2.0], "side"), (["clip": c], "name"), (["name": "Eva", "clip": c, "at": 2.5], "are left"), (["name": "Eva", "clip": c, "side": "up"], "left, center or right")] as [([String: Any], String)] {
            do { _ = try await edit(d, [["do": "lower_third"].merging(bad) { a, _ in a }]); XCTFail("\(bad)") } catch { XCTAssertTrue((error as? EditError)?.text.contains(why) == true, "\(error)") }
        }
        _ = i
    }

    /// A model changes many things at once by what they are like, through the same line it really uses, while the person
    /// edits in the window (another process with the same files). What the person touched since stays as they left it.
    func testManyThingsAtOnceWhileThePersonEdits() async throws {
        let found = try await Footage.look(at: folder), doc = try Footage.start(["Spolu"], from: folder, found, canvas: Canvas(), in: store)[0]
        let id = doc.project.id, short = String(id.uuidString.prefix(8)), window = DocStore(root: store.root)
        let model = Assistant(store: store, client: "tester")
        func ask(_ list: [[String: Any]]) async throws -> String { try await model.edit(["project": short, "job": "Vzhled", "edits": list]) }
        func now() async throws -> ProjectDoc { try await window.copy(id) }
        _ = try await ask([["do": "insert", "src": "A1", "from": 0, "to": 2, "after": "start", "as": "a"], ["do": "insert", "src": "A1", "from": 3, "to": 5, "after": "a", "as": "b"],
                           ["do": "insert", "src": "A1", "from": 6, "to": 8, "after": "b"], ["do": "text", "clip": "a", "at": 0.2, "length": 1, "text": "První"],
                           ["do": "text", "clip": "b", "at": 3.2, "length": 1, "text": "Druhý"], ["do": "text", "clip": "b", "at": 4.0, "length": 0.5, "text": "Třetí"]])
        var d = try await now()
        let c = d.project.clips.map(\.id), t = d.project.overlays.map(\.id), l = t.map { d.name($0) }
        _ = try await ask([["do": "text_style", "layer": l[0], "set": ["size": 0.09]]])

        // the person: a color on the second clip, a size of the third text, the last clip gone
        var big = d.project.overlays[2].style
        big.size = 0.2
        try await window.session(id) { [big] d in
            try d.perform([.filter(clip: c[1], LookFilter(id: "retro"))], what: "barva")
            try d.perform([.textStyle(layer: t[2], big)], what: "velký text")
            try d.perform([.delete(clip: c[2])], what: "pryč")
        }
        let out = try await ask([["do": "filter", "clip": ["faces": false], "filter": "bw"], ["do": "adjust", "clip": ["src": ["A1"]], "set": ["contrast": 0.2]],
                                 ["do": "text_style", "layer": "all", "like": l[0]]])
        d = try await now()
        XCTAssertEqual(d.project.clips.map(\.id), [c[0], c[1]])
        XCTAssertEqual(d.project.clips.map { $0.filter?.id }, ["bw", "retro"], out)
        // (a clip the person graded keeps its whole look, not only the filter)
        XCTAssertEqual(d.project.clips.map(\.effects.contrast), [0.2, 0], out)
        XCTAssertEqual(d.project.overlays.map(\.style.size), [0.09, 0.09, 0.2], out)
        XCTAssertTrue(out.contains("barva") && out.contains("velký text"), out)
        XCTAssertTrue(out.contains("note: filter with faces false: c1, c2"), out)

        // the same when only one clip is like that: it is left out, the rest of the list is done
        try await window.session(id) { d in
            try d.perform([.delete(clip: c[0])], what: "pryč")
            try d.perform([.filter(clip: c[1], LookFilter(id: "retro", strength: 0.4))], what: "slaběji")
        }
        let one = try await ask([["do": "filter", "clip": ["faces": false], "filter": "bw"], ["do": "volume", "clip": "all", "to": 0.5]])
        d = try await now()
        XCTAssertEqual(d.project.clips.map { $0.filter?.strength }, [0.4], one)
        XCTAssertEqual(d.project.clips.map(\.volume), [0.5], one)
        XCTAssertTrue(one.contains("slaběji"), one)
    }

    func testAPhotoAndChoosingClips() async throws {
        let ctx = CGContext(data: nil, width: 90, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 0.9, green: 0.5, blue: 0.1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 90, height: 160))
        let photo = folder.appendingPathComponent("foto.png"), to = CGImageDestinationCreateWithURL(photo as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(to, ctx.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(to))
        let found = try await Footage.look(at: folder), doc = try Footage.start(["x"], from: folder, found, canvas: Canvas(), in: store)[0]
        let (a, b) = (try XCTUnwrap(doc.spoken.first { $0.title == "C0001" }?.name), try XCTUnwrap(doc.spoken.first { $0.title == "foto" }?.name))
        var (d, _) = try await edit(doc, [["do": "insert", "src": a, "from": 0, "to": 2, "after": "start", "as": "video"], ["do": "insert", "src": b, "from": 0, "to": 1.5, "after": "video"]])
        XCTAssertEqual(d.project.clips.map(\.still), [false, true])
        (d, _) = try await edit(d, [["do": "filter", "clip": ["src": b], "filter": "bw"], ["do": "adjust", "clip": "all", "set": ["glow": 0.4, "contrast": 0.1]],
                                    ["do": "effect", "clip": ["src": a, "faces": false], "effect": "dadcam", "set": ["strength": 0.5]]])
        XCTAssertEqual(d.project.clips.map { $0.filter?.id }, [nil, "bw"])
        XCTAssertEqual(d.project.clips.map(\.effects.bloom), [0.4, 0.4])
        XCTAssertEqual(d.project.clips[0].fxs.map(\.dadcamSettings.strength), [0.5])
        do { _ = try await edit(d, [["do": "adjust", "clip": "all", "set": ["lesk": 1]]]); XCTFail() } catch { XCTAssertTrue((error as? EditError)?.text.contains("has no \"lesk\"") == true, "\(error)") }
        do { _ = try await edit(d, [["do": "filter", "clip": ["barva": 1], "filter": "bw"]]); XCTFail() } catch { XCTAssertTrue((error as? EditError)?.text.contains("can't be chosen by") == true, "\(error)") }
        do { _ = try await edit(d, [["do": "filter", "clip": "all", "filter": "Sunny Look"]]); XCTFail() } catch { XCTAssertTrue((error as? EditError)?.text.contains("no filter or LUT") == true, "\(error)") }
    }

    /// A model sees only the folders it was given.
    func testFoldersAModelMayLookInto() async throws {
        let a = Assistant(store: store, client: "m"), tool = a.tools.first { $0.name == "footage" }!
        do { _ = try await tool.run(["folder": folder.path]); XCTFail() } catch { XCTAssertTrue((error as? EditError)?.text.contains("has not given you this folder") == true, "\(error)") }
        a.folders = [folder]
        guard case let .text(t) = try await tool.run(["folder": folder.path]) else { return XCTFail() }
        XCTAssertTrue(t.contains("C0001.mov"), t)
        do { _ = try await tool.run(["folder": folder.path + "/../"]); XCTFail() } catch {}
        // added and taken away while the model is connected
        var now: [URL] = []
        a.given = { now }
        do { _ = try await tool.run(["folder": folder.path]); XCTFail() } catch {}
        now = [folder]
        _ = try await tool.run(["folder": folder.path])
    }

    /// A model asks for a folder, the person answers in the window.
    func testAModelAsksToBeLetIn() async throws {
        let a = Assistant(store: store, client: "m"), tool = a.tools.first { $0.name == "footage" }!
        a.mayAsk = true
        var given: [URL] = []
        a.given = { given }
        func asked(_ path: String) async -> String {
            do { _ = try await tool.run(["folder": path]); return "" } catch { return (error as? EditError)?.text ?? "\(error)" }
        }
        /// The window: shows the question, and the person clicks.
        func window(_ answer: FolderAsk.Answer) -> Task<Int, Never> {
            Task {
                for _ in 0..<200 {
                    if var q = FolderAsk.all(self.store).last(where: { $0.isOpen }) {
                        q.shown = true
                        try? q.write(self.store)
                        try? await Task.sleep(for: .milliseconds(300))
                        if answer == .yes { given = [self.folder]; q.gave = self.folder.path }
                        q.answer = answer
                        try? q.write(self.store)
                        return 1
                    }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                return 0
            }
        }
        // too much, and no window
        for wide in ["/", "/Users", "/Volumes", NSHomeDirectory(), NSHomeDirectory() + "/Library/Mail", "/System"] {
            let t = await asked(wide)
            XCTAssertTrue(t.contains("is too much"), "\(wide): \(t)")
        }
        XCTAssertTrue(FolderAsk.all(store).isEmpty)
        let alone = await asked(folder.path)
        XCTAssertTrue(alone.contains("window isn't open"), alone)
        // no, and it isn't asked again
        var person = window(.no)
        let no = await asked(folder.path)
        XCTAssertTrue(no.contains("said no"), no)
        var clicks = await person.value
        XCTAssertEqual(clicks, 1)
        let again = await asked(folder.path)
        XCTAssertTrue(again.contains("said no") && FolderAsk.all(store).filter(\.isOpen).isEmpty, again)
        // yes, to a folder it only knew by name: the same call goes on
        person = window(.yes)
        guard case let .text(t) = try await tool.run(["folder": "Klub"]) else { return XCTFail() }
        clicks = await person.value
        XCTAssertEqual(clicks, 1)
        XCTAssertTrue(t.contains("C0001.mov"), t)
        // shown, but nobody clicks: it says where the question is
        FolderAsk.limit = 1
        defer { FolderAsk.limit = 28 }
        given = []
        let quiet = Task { while !Task.isCancelled { for var q in FolderAsk.all(self.store) where !q.shown { q.shown = true; try? q.write(self.store) }; try? await Task.sleep(for: .milliseconds(30)) } }
        let waits = await asked("/Volumes/Disk/Klub")
        quiet.cancel()
        XCTAssertTrue(waits.contains("Pustit"), waits)
    }
}
