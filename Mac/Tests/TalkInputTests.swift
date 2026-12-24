import AVFoundation
import XCTest
@testable import Bombocut

/// What a model asks for a podcast and a vlog, from the words it writes to the timeline.
@MainActor
final class TalkInputTests: XCTestCase {
    private var made: [URL] = []

    override func setUp() async throws { Footage.transcribes = false }
    override func tearDown() async throws {
        for u in made { try? FileManager.default.removeItem(at: u) }
        made = []
    }

    private func say(_ text: String, from: Double, every: Double = 0.4) -> [Spoken.Word] {
        text.split(separator: " ").enumerated().map { k, w in .init(text: String(w), from: from + Double(k) * every, to: from + Double(k) * every + every * 0.8) }
    }
    /// A film of its own, others may use the drawn one.
    private func film() async throws -> String {
        let name = UUID().uuidString + ".mov", from = Paths.mediaURL(try await Drawn.movie())
        try FileManager.default.copyItem(at: from, to: Paths.mediaURL(name))
        made.append(Paths.mediaURL(name))
        return name
    }
    private func podcast() throws -> ProjectDoc {
        var d = ProjectDoc(RigTests.project())
        d.know(["c1", "c2", "c3a", "c3b"].map { Listed(media: $0, title: $0, length: 600) } + [Listed(media: "m1", title: "Mikrofon Zuzana", length: 600, sound: true), Listed(media: "m2", title: "Mikrofon Laura", length: 590, sound: true)])
        return d
    }
    private func name(_ d: ProjectDoc, _ media: String) -> String { d.spoken.first { $0.media == media }!.name }
    @discardableResult private func edit(_ d: inout ProjectDoc, _ list: [[String: Any]]) async throws -> EditInput {
        let i = try await EditInput.read(list, d, why: false)
        try d.perform(i.steps.map(\.command), what: "x", loose: Set(i.steps.indices.filter { i.steps[$0].loose }))
        return i
    }

    // MARK: A podcast

    func testThePausesGoFromAllOfIt() async throws {
        var d = try podcast()
        // m2 began four seconds later
        try d.heard(say("dobrý den ehm vítejte", from: 10) + say("a dnes", from: 20) + say("tak jdeme", from: 40), in: "m1")
        let was = d.project.duration
        let i = try await edit(&d, [["do": "clean", "pauses": 2]])
        XCTAssertEqual(i.steps.count, 1)
        XCTAssertTrue(i.notes[0].contains("2 pauses, 1 hesitations"), i.notes[0])
        let words = await EditInput(d).talk().words
        XCTAssertEqual(words.map(\.text), ["dobrý", "den", "vítejte", "a", "dnes", "tak", "jdeme"])
        XCTAssertTrue(zip(words, words.dropFirst()).allSatisfy { $1.start - $0.end < 0.45 && $1.start >= $0.end - 0.001 })
        XCTAssertLessThan(d.project.duration, was - 26)
        // all of it in one step back
        XCTAssertEqual(try d.undo().isEmpty, false)
        XCTAssertEqual(d.project.duration, was, accuracy: 0.001)
        let again = try await edit(&d, [["do": "clean", "pauses": 2], ["do": "clean", "pauses": 2]])
        XCTAssertEqual(again.steps.count, 1, "the second time there is nothing to clean")
    }

    func testEveryWordOnce() async throws {
        var d = try podcast()
        try d.heard(say("já jsem první", from: 10) + say("a já druhá", from: 20), in: "m1")
        try d.heard(say("já jsem prví", from: 6.02) + say("a já druhá", from: 16.02), in: "m2")
        let rig = d.project.rig!, all = Dictionary(uniqueKeysWithValues: d.spoken.map { ($0.media, $0.words) })
        // nobody knows who speaks: the first microphone is enough
        XCTAssertEqual(rig.once(all, said: nil).keys.sorted(), ["m1"])
        let one = rig.once(all, said: [.init(who: "m1", from: 9.9, to: 11.5), .init(who: "m2", from: 19.8, to: 21.5)])
        XCTAssertEqual(one["m1"]?.map(\.text), ["já", "jsem", "první"])
        XCTAssertEqual(one["m2"]?.map(\.text), ["a", "já", "druhá"])
        // captions lie where it is heard, also behind a cut
        try d.perform([.cut(media: "m1", from: 12, to: 17)], what: "x")
        try await edit(&d, [["do": "captions", "language": "cs"]])
        let w = d.project.captionTracks[0].words
        XCTAssertEqual(w.map(\.text), ["já", "jsem", "první", "a", "já", "druhá"])
        XCTAssertEqual(w[3].start, 15, accuracy: 0.01)
    }

    func testAShotOverAPodcast() async throws {
        let movie = try await film()
        var d = try podcast()
        d.know(["c1", "c2", "c3a", "c3b", "m1", "m2"].map { Listed(media: $0, title: $0, length: 600) } + [Listed(media: movie, title: "ruce", length: 6)])
        try d.heard(say("podívejte se na ruce", from: 100), in: "m1")
        let was = d.project, m1 = name(d, "m1"), shot = name(d, movie)
        try await edit(&d, [["do": "cut", "src": m1, "from": 20, "to": 30], ["do": "over", "src": shot, "from": 1, "to": 4, "of": m1, "word": 4, "as": "r"]])
        let p = d.project, o = try XCTUnwrap(p.overlays.first { $0.clip?.clip.mediaFile == movie })
        XCTAssertEqual(o.start, 101.2 - 10, accuracy: 0.01)
        XCTAssertEqual(o.duration, 3, accuracy: 0.01)
        XCTAssertEqual(o.volume, 0)
        XCTAssertGreaterThan(o.lane ?? 0, 3, "above all cameras")
        XCTAssertEqual(p.duration, was.duration - 10, accuracy: 0.01)
        XCTAssertEqual(p.rigShots.map(\.camera), was.rigShots.map(\.camera))
        XCTAssertEqual(p.overlays.count - 1, was.overlays.count + 1, "the cameras are only cut")
        // names and parts by the same words
        try await edit(&d, [["do": "parts", "parts": [["name": "Úvod", "clip": "c1"], ["name": "Ruce", "of": m1, "word": 1]]], ["do": "lower_third", "name": "Zuzana", "of": m1, "at": 100]])
        XCTAssertEqual(d.project.parts?.map(\.start).last ?? 0, 90, accuracy: 0.01)
        XCTAssertEqual(d.project.names.first.map { d.project.overlays[$0.name].start } ?? 0, 90, accuracy: 0.01)
        // what was cut out isn't there
        do { try await edit(&d, [["do": "over", "src": shot, "of": m1, "at": 25]]); XCTFail("cut out") } catch let e as EditError { XCTAssertTrue(e.text.contains("cut out"), e.text) }
        try await edit(&d, [["do": "delete_layer", "layer": d.name(o.id)]])
        XCTAssertNil(d.project.overlays.first { $0.clip?.clip.mediaFile == movie })
    }

    /// Somebody hums into their own microphone, the other one hears it from afar.
    private func microphone(_ file: String, _ long: Double, loud: [ClosedRange<Double>], far: [ClosedRange<Double>]) throws {
        let rate = 16_000.0, n = Int(long * rate), url = Paths.mediaURL(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        var dice = SwitchingTests.Dice(s: 99)
        for i in 0..<n {
            let t = Double(i) / rate, v: Float = loud.contains { $0.contains(t) } ? 0.4 : far.contains { $0.contains(t) } ? 0.04 : 0.001
            b.floatChannelData![0][i] = v * Float.random(in: -1...1, using: &dice)
        }
        try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]).write(from: b)
        made.append(url)
    }

    func testTheCamerasByAModel() async throws {
        let id = UUID().uuidString, a: [ClosedRange<Double>] = [1...20, 41...59, 90...118], b: [ClosedRange<Double>] = [21...40, 60...89]
        try microphone("\(id)-1.caf", 120, loud: a, far: b)
        try microphone("\(id)-2.caf", 120, loud: b, far: a)
        func part(_ f: String, _ mic: Bool, _ n: Int) -> Rig.Part {
            var p = Rig.Part(file: f, name: f, length: 120, isMic: mic, number: n)
            (p.at, p.how, p.sure, p.heard) = (0, Rig.Part.sound, 1, mic)
            return p
        }
        var p = Project(name: "x")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.layRig([part("k1", false, 1), part("k2", false, 2), part("k3", false, 3), part("\(id)-1.caf", true, 1), part("\(id)-2.caf", true, 2)], made: [:])
        var d = ProjectDoc(p)
        d.know(["k1", "k2", "k3", "\(id)-1.caf", "\(id)-2.caf"].map { Listed(media: $0, title: $0, length: 120, sound: $0.hasSuffix("caf")) })
        let m = [1, 2].map { name(d, "\(id)-\($0).caf") }
        // nobody said who is where and there are no such videos: it says what to do
        do { try await edit(&d, [["do": "cameras"]]); XCTFail("nobody knows") } catch let e as EditError {
            XCTAssertTrue(e.text.contains("on_camera") && e.text.contains("\(m[0]) "), e.text)
        }
        do { try await edit(&d, [["do": "on_camera", "camera": 1, "who": "Karel"]]); XCTFail("who is Karel") } catch let e as EditError { XCTAssertTrue(e.text.contains(m[0]), e.text) }
        let i = try await edit(&d, [["do": "on_camera", "camera": 1, "who": m[0]], ["do": "on_camera", "camera": 2, "who": m[1]], ["do": "on_camera", "camera": 3, "who": "everybody"], ["do": "cameras", "pace": "lively"]])
        XCTAssertTrue(i.notes.last?.contains("shots, the shortest") == true, "\(i.notes)")
        let s = d.project.rigShots
        for (t, n) in [(12.0, 1), (30, 2), (50, 1), (66, 2), (96, 1)] { XCTAssertEqual(s.first { $0.from <= t && $0.to > t }?.camera, n, "at \(t): \(s)") }
        XCTAssertTrue(s.contains { $0.camera == 3 })
        XCTAssertGreaterThan(s.map(\.length).min() ?? 0, 1.3)
        XCTAssertEqual(s.last?.to ?? 0, d.project.duration, accuracy: 0.001)
        XCTAssertTrue(DocText(doc: d).timeline(d.project).contains("on it \(m[1])"))
        // after a cut once more, in one step back
        let shots = s.count
        try await edit(&d, [["do": "cut", "src": m[0], "from": 25, "to": 80], ["do": "cameras", "pace": "calm"]])
        XCTAssertLessThan(d.project.rigShots.count, shots)
        _ = try d.undo()
        XCTAssertEqual(d.project.rigShots.count, shots)
    }

    // MARK: A vlog

    func testAVlogFromItsTalk() async throws {
        var files: [String] = []
        for _ in 0..<4 { files.append(try await film()) }
        let day = Date(timeIntervalSince1970: 1_790_000_000)
        var d = ProjectDoc(Project(name: "Vlog"))
        // inserted as they came, filmed in another order
        // (those with the talk say they are longer than they are, nobody plays them)
        d.know(zip(files, [(300.0, 14.0), (100, 14), (160, 6), (320, 6)]).map { Listed(media: $0, title: "x", length: $1.1, taken: day + $1.0) })
        try d.heard(say("tak jsme tady na tom kopci a je to nádhera fakt že jo. A teď půjdeme dolů k řece", from: 2), in: files[0])
        try d.heard(say("ahoj dneska jdeme na výlet a vezmu vás s sebou na kopec. Bude to stát za to uvidíte", from: 1), in: files[1])
        let names = d.spoken.map(\.name)
        let i = try await edit(&d, [["do": "vlog"], ["do": "over", "length": 2.5]])
        let p = d.project
        XCTAssertEqual(p.rig?.kind, Rig.vlog)
        XCTAssertEqual(p.clips.map(\.mediaFile), [files[1], files[0]], "by the time it was filmed")
        XCTAssertEqual(p.clips[0].inPoint, 0.7, accuracy: 0.01)
        XCTAssertLessThan(p.clips[1].outPoint, 12)
        XCTAssertTrue(i.notes.contains { $0.contains("without speech") && $0.contains(names[2]) && $0.contains(names[3]) }, "\(i.notes)")
        let over = p.overlays.sorted { $0.start < $1.start }
        XCTAssertEqual(over.map { $0.clip?.clip.mediaFile }, [files[2], files[3]])
        XCTAssertTrue(over.allSatisfy { $0.volume == 0 && abs($0.duration - 2.5) < 0.05 })
        XCTAssertGreaterThan(over[0].start, 1.9, "the face is seen first")
        XCTAssertLessThanOrEqual(over.last!.end, p.duration)
        // a shot by hand, and one that isn't possible
        try await edit(&d, [["do": "delete_layer", "layer": d.name(over[0].id)], ["do": "over", "src": names[2], "from": 1, "to": 3, "clip": "c1", "at": 5]])
        XCTAssertEqual(d.project.overlays.first { $0.clip?.clip.mediaFile == files[2] }?.start ?? 0, 5 - p.clips[0].inPoint, accuracy: 0.01)
        do { try await edit(&d, [["do": "vlog"]]); XCTFail("the timeline isn't empty") } catch {}
    }

    func testCleaningAVlog() async throws {
        var p = Project(name: "x")
        p.clips = [("a", 30.0), ("b", 20)].map { f, l in Clip(mediaFile: f, sourceDuration: l) }
        var d = ProjectDoc(p)
        try d.heard(say("dneska je hezky", from: 1) + say("dneska je hezky a jdeme ven", from: 6) + say("um", from: 12) + say("na kopec", from: 13), in: "a")
        try d.heard(say("a jsme tady", from: 4), in: "b")
        let i = try await edit(&d, [["do": "clean", "pauses": 1.5, "again": true]])
        XCTAssertTrue(i.notes[0].contains("said 2 times"), i.notes[0])
        let w = await EditInput(d).talk().words
        XCTAssertEqual(w.map(\.text).joined(separator: " "), "dneska je hezky a jdeme ven na kopec a jsme tady")
        XCTAssertFalse(d.project.clips.contains { $0.duration < 0.05 })
        do { try await edit(&d, [["do": "clean", "pauses": 0.1]]); XCTFail("too short") } catch {}
    }

    /// Whatever a newer model writes down is read again.
    func testTheyAreKept() throws {
        let shot = EditCommand.Shot(new: UUID(), media: "a", from: 1, to: 2, length: 3, clip: UUID(), at: 1, like: .init(aspect: 1.5))
        for c: EditCommand in [.kind(Rig.vlog), .onCamera(2, voice: "v1", wide: false), .clean([.init(media: "a", from: 1, to: 2)]), .over(shot)] {
            XCTAssertEqual(try JSONDecoder().decode(EditCommand.self, from: JSONEncoder().encode(c)), c)
        }
        var p = Project(name: "")
        XCTAssertThrowsError(try p.apply(.kind("film")))
        XCTAssertThrowsError(try p.apply(.onCamera(1, voice: nil, wide: true)))
        try p.apply(.kind(Rig.podcast))
        XCTAssertTrue(p.isPodcast)
    }
}
