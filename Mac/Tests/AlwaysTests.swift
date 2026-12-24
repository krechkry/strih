import AppKit
import AVFoundation
import XCTest
@testable import Bombocut

/// What is at hand in every project: the app's GIFs and arrows, and the person's own things.
@MainActor final class AlwaysTests: XCTestCase {
    private var root: URL!
    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("always-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        Paths.ensure()
        try? FileManager.default.removeItem(at: OwnThing.store)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: OwnThing.store)
    }

    /// A see-through picture: a full red square in the left half, nothing in the right one.
    private func logo(_ w: Int, _ h: Int) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        return c.makeImage()!
    }
    private func film(_ i: CGImage) async throws -> Clip {
        let u = try await StillVideo.make(from: i, to: Paths.mediaURL(Clip.clearName + UUID().uuidString + ".mov"), alpha: true)
        return StillVideo.clip(u, size: try await Media.probe(u).size)
    }

    func testTheList() throws {
        let at = root.appendingPathComponent("things.json")
        XCTAssertEqual(OwnThing.load(at), [])
        var a = OwnThing(file: "clear-a.mov", name: "Logo", number: 1, kind: .photo, length: 60, aspect: 3), b = OwnThing(file: "b.wav", name: "Znělka", number: 4, kind: .sound, length: 7)
        a.clip = Clip(mediaFile: "clear-a.mov", sourceDuration: 60)
        b.from = 1
        try OwnThing.save([a, b], at)
        XCTAssertEqual(OwnThing.load(at), [a, b])
        XCTAssertEqual(OwnThing.find("T4", in: [a, b])?.name, "Znělka")
        XCTAssertNil(OwnThing.find("T2", in: [a, b]))
        XCTAssertEqual(OwnThing.said([a, b]), "T1 \"Logo\" picture, see-through; T4 \"Znělka\" sound 7.00 s")
        // one that can't be read doesn't take the others with it
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: at)) as? [[String: Any]])
        raw.insert(["file": 5], at: 1)
        try JSONSerialization.data(withJSONObject: raw).write(to: at)
        XCTAssertEqual(OwnThing.load(at).map(\.name), ["Logo", "Znělka"])
        // and the next save writes it back as it was
        a.gone = Date()
        try OwnThing.save([a, b], at)
        raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: at)) as? [[String: Any]])
        XCTAssertEqual(raw.compactMap { $0["file"] as? Int }, [5])
        // one that was deleted is only for the step back
        XCTAssertEqual(OwnThing.load(at), [b])
        XCTAssertEqual(OwnThing.load(at, gone: true), [a, b])
        // a list that makes no sense isn't written over
        try Data("{ nonsense".utf8).write(to: at)
        XCTAssertEqual(OwnThing.load(at), [])
        try OwnThing.save([b], at)
        XCTAssertEqual(OwnThing.load(at), [b])
        let beside = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("things.") && $0 != at }
        XCTAssertEqual(try beside.map { try String(contentsOf: $0, encoding: .utf8) }.filter { $0 == "{ nonsense" }.count, 1)
    }

    func testAFileAProjectSaysStays() throws {
        let steps = root.appendingPathComponent("x/steps")
        try FileManager.default.createDirectory(at: steps, withIntermediateDirectories: true)
        try Data(#"{"clips":[{"mediaFile":"clear-a.mov"}]}"#.utf8).write(to: steps.appendingPathComponent("4.json"))
        try Data(#"{"note":"\"b c.mov\" and xclear-d.mov"}"#.utf8).write(to: steps.appendingPathComponent("5.json"))
        let all: Set = ["clear-a.mov", "clear-b.mov", "clear-d.mov", "b c.mov"]
        XCTAssertEqual(OwnThing.used(all, in: [root, root.appendingPathComponent("nothing")]), ["clear-a.mov", "b c.mov"])
        // what can't be read may say any of them
        let shut = steps.appendingPathComponent("6.json")
        try Data("{}".utf8).write(to: shut)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: shut.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: shut.path) }
        XCTAssertEqual(OwnThing.used(all, in: [root]), all)
    }

    func testASeeThroughPicture() async throws {
        for (w, h) in [(300, 100), (15, 5)] {
            let c = try await film(logo(w, h)), g = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(c.mediaFile)))
            defer { try? FileManager.default.removeItem(at: Paths.mediaURL(c.mediaFile)) }
            let i = try await g.image(at: .zero).image
            let r = NSBitmapImageRep(cgImage: i), y = i.height / 2
            XCTAssertGreaterThan(r.colorAt(x: i.width / 6, y: y)?.alphaComponent ?? 0, 0.95, "\(w)")
            XCTAssertLessThan(r.colorAt(x: i.width * 5 / 6, y: y)?.alphaComponent ?? 1, 0.05, "\(w)")
            // whole and half as big as the frame, one in the shape of the video covers it
            let m = c.asMark(on: 16.0 / 9)
            XCTAssertFalse(m.fill)
            XCTAssertEqual(m.transform.scale, 0.5)
            XCTAssertEqual(c.asMark(on: c.aspect ?? 3).transform.scale, 1)
        }
    }

    func testNames() {
        let all = GifItem.app.map(\.call)
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertTrue(all.contains("arrow") && all.contains("squat"))
        XCTAssertNil(BomboDance.of("gif-squat.mov"))
        for d in BomboDance.allCases {
            XCTAssertNotNil(d.film, d.rawValue)
            XCTAssertEqual(BomboDance.of(d.fileName), d)
        }
    }

    func testEditsOfAModel() async throws {
        let store = DocStore(root: root.appendingPathComponent("edits")), file = try await AssistantTests.movie()
        let clip = try await film(logo(300, 100)), sound = OwnThing(file: file, name: "Znělka", number: 2, kind: .sound, length: 8)
        var own = OwnThing(file: clip.mediaFile, name: "Logo", number: 1, kind: .photo, length: 60, aspect: 3)
        own.clip = clip
        try OwnThing.save([own, sound])
        defer { try? FileManager.default.removeItem(at: Paths.mediaURL(clip.mediaFile)) }
        var p = Project(name: "Zkouška")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.clips = [Clip(mediaFile: file, sourceDuration: 8)]
        try store.add(ProjectDoc(p))
        try store.allow(p.id, "tester", Access(see: .frames, trust: .direct))
        let model = Assistant(store: store, client: "tester"), window = DocStore(root: store.root)
        func ask(_ list: [[String: Any]]) async throws { _ = try await model.edit(["project": String(p.id.uuidString.prefix(8)), "job": "GIF", "edits": list]) }
        func refused(_ x: [String: Any], _ word: String) async {
            do { try await ask([x]); XCTFail("taken: \(x)") } catch { XCTAssertTrue(((error as? EditError)?.text ?? "").contains(word), "\(error)") }
        }
        try await ask([["do": "gif", "name": "Arrow", "clip": "c1", "at": 1, "length": 2, "x": 0.2, "y": 0.75, "size": 0.35, "turn": 90, "color": "#ff0000"],
                       ["do": "gif", "name": "T1", "clip": "c1", "at": 4, "size": 0.25], ["do": "gif", "name": "squat", "clip": "c1", "at": 6]])
        let made = try await window.copy(p.id).project, l = made.overlays.sorted { $0.start < $1.start }
        XCTAssertEqual(l.map(\.start), [1, 4, 6])
        guard case .sticker(let name, let color) = l[0].kind else { return XCTFail("\(l[0].kind)") }
        XCTAssertTrue(name.hasSuffix("arrow"))
        XCTAssertEqual(color, RGBA(r: 1, g: 0, b: 0))
        XCTAssertEqual(l[0].duration, 2)
        XCTAssertEqual(l[0].markSize, 0.35, accuracy: 0.001)
        XCTAssertEqual(l[0].transform.x, -0.3, accuracy: 0.001)
        XCTAssertEqual(l[0].transform.y, 0.25, accuracy: 0.001)
        XCTAssertEqual(l[0].transform.rotation, .pi / 2, accuracy: 0.001)
        XCTAssertEqual(l[1].kind.mediaFile, clip.mediaFile)
        XCTAssertEqual(l[1].markSize, 0.25, accuracy: 0.001)
        // (what is left of the video is all it can last)
        XCTAssertEqual(l[2].kind.mediaFile, BomboDance.squat.fileName)
        XCTAssertLessThanOrEqual(l[2].end, 8.001)
        // the logo is with the texts, over any shot
        XCTAssertEqual(l.map { made.sorts().of[$0.id] }, [.texts, .texts, .texts])
        await refused(["do": "gif", "name": "T2", "clip": "c1", "at": 1], "sound")
        await refused(["do": "gif", "name": "T9", "clip": "c1", "at": 1], "no GIF")
        await refused(["do": "gif", "name": "arrow", "clip": "c1", "at": 1, "x": 2], "parts of the picture")
        await refused(["do": "insert", "src": "T1", "after": "c1"], "\"do\":\"gif\"")
        try await ask([["do": "music", "src": "T2", "clip": "c1", "at": 0, "length": 3]])
        let now = try await window.copy(p.id).project
        XCTAssertEqual(now.audio.map(\.file), [file])
        XCTAssertTrue(EditInput.always().contains("T1 \"Logo\" picture, see-through"))
    }
}
