import UIKit
import XCTest
@testable import Bombocut

/// Effects stack (iOS 1.5 13): several effects on a clip or layer, in order, saved so older projects open unchanged.
@MainActor
final class FXStackTests: XCTestCase {

    private func clip() -> Clip { Clip(mediaFile: "a.mov", sourceDuration: 4) }

    /// The effects remember their last settings on the phone (`FXMemory`): each test starts from the factory ones
    /// and puts back what was there, so a run never depends on an earlier run or another test.
    private var savedMemory: [String: Any] = [:]
    private let memoryKeys = FXKind.allCases.map { "fxLast." + $0.rawValue }

    override func setUp() async throws {
        try await super.setUp()
        let d = UserDefaults.standard
        savedMemory = [:]
        for k in memoryKeys {
            if let v = d.object(forKey: k) { savedMemory[k] = v }
            d.removeObject(forKey: k)
        }
    }

    override func tearDown() async throws {
        let d = UserDefaults.standard
        for k in memoryKeys {
            if let v = savedMemory[k] { d.set(v, forKey: k) } else { d.removeObject(forKey: k) }
        }
        try await super.tearDown()
    }

    private func stillClip() async throws -> Clip {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("fxstack-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 4)
    }

    func testOneEffectIsSavedExactlyAsBefore() throws {
        var c = clip()
        c.fxs = [ClipFX.factory(.vhs)]
        let json = String(data: try JSONEncoder().encode(c), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("moreFX"))
        XCTAssertEqual(try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c)).fxs.map(\.kind), [.vhs])
    }

    func testStackRoundTripKeepsOrder() throws {
        var c = clip()
        c.fxs = [ClipFX.factory(.dadcam), ClipFX.factory(.vhs), ClipFX.factory(.dropShadow)]
        XCTAssertEqual(c.fx?.kind, .dadcam)   // an older app or Android reads this one
        let back = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.fxs, c.fxs)

        var o = Overlay(kind: .image(file: "x.png"), start: 0, duration: 2)
        o.fxs = [ClipFX.factory(.contactShadow), ClipFX.factory(.cameraShake)]
        let ob = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(ob.fxs.map(\.kind), [.contactShadow, .cameraShake])
    }

    func testOneOfEachKindAndUnknownOnesLeftOut() throws {
        var c = clip()
        c.fxs = [ClipFX.factory(.vhs), ClipFX.factory(.vhs), ClipFX.factory(.dadcam)]
        XCTAssertEqual(c.fxs.map(\.kind), [.vhs, .dadcam])
        // a newer app's effect this one doesn't know: the rest still opens
        var dict = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as! [String: Any]
        var more = dict["moreFX"] as! [Any]
        more.insert(["kind": "hologram"], at: 0)
        dict["moreFX"] = more
        let back = try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertEqual(back.fxs.map(\.kind), [.vhs, .dadcam])
    }

    func testTimeEffectFirstInOrderWins() {
        var a = ClipFX.factory(.stopMotion)
        a.stopMotion?.fps = 6
        let b = ClipFX.factory(.slowShutter)
        XCTAssertEqual([a, b].steps?.fps, 6)
        XCTAssertEqual([a, b].steps?.open ?? 0, 0, accuracy: 1e-9)
        XCTAssertGreaterThan([b, a].steps?.open ?? 0, 0)
        XCTAssertNil([ClipFX.factory(.vhs)].steps)
    }

    func testWarnings() {
        XCTAssertNil(FXStack.warning([ClipFX.factory(.vhs), ClipFX.factory(.dropShadow)]))
        XCTAssertNotNil(FXStack.warning([ClipFX.factory(.stopMotion), ClipFX.factory(.slowShutter)]))
        XCTAssertNotNil(FXStack.warning([ClipFX.factory(.cameraShake), ClipFX.factory(.slowShutter)]))
        XCTAssertNotNil(FXStack.warning([ClipFX.factory(.dadcam), ClipFX.factory(.censor), ClipFX.factory(.vhs)]))
    }

    func testPanelTogglesOrderAndUndo() async throws {
        var p = Project(name: "Stack")
        p.clips = [try await stillClip()]
        p.overlays = [Overlay(kind: .image(file: "x.png"), start: 0, duration: 2)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = p.overlays[0].id

        model.toggleFX(.vhs)
        model.toggleFX(.dadcam)
        XCTAssertEqual(model.selectedFXs.map(\.kind), [.vhs, .dadcam])
        model.setFXOrder(model.selectedFXs.reversed())
        XCTAssertEqual(model.selectedFXs.map(\.kind), [.dadcam, .vhs])
        // Adjust works on the one it is open on (the date flipped, so it is a real change whatever VHS started with)
        model.fxFocus = .vhs
        let dateWas = model.selectedFX?.vhsSettings.date ?? true
        let dadcamWas = model.selectedFXs.first(.dadcam)
        model.changeFX { $0.vhs?.date = !dateWas }
        XCTAssertEqual(model.project.overlays[0].fxs.first(.vhs)?.vhsSettings.date, !dateWas)
        XCTAssertEqual(model.project.overlays[0].fxs.first(.dadcam), dadcamWas)
        // a second tap takes it off
        model.toggleFX(.dadcam)
        XCTAssertEqual(model.selectedFXs.map(\.kind), [.vhs])
        // one undo step each
        model.undo()
        XCTAssertEqual(model.selectedFXs.map(\.kind), [.dadcam, .vhs])
        model.undo()
        model.undo()
        XCTAssertEqual(model.selectedFXs.map(\.kind), [.vhs, .dadcam])
        model.undo()
        model.undo()
        XCTAssertEqual(model.selectedFXs, [])
    }
}
