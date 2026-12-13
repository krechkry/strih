import UIKit
import XCTest
@testable import Bombocut

/// The Effects panel's Apply to: All clips, or Pick clips in the timeline (Krystof 2026-12-06), like the
/// transitions. The effect comes along with its settings, in one undo step.
@MainActor
final class FXPickTests: XCTestCase {
    private func stillClip() async throws -> Clip {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("fxpick-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 2)
    }

    func testPickClipsGivesTheEffectOnlyToThePickedClips() async throws {
        var p = Project(name: "FX pick")
        let c = try await stillClip()
        p.clips = (0..<4).map { _ in var n = c; n.id = UUID(); return n }
        var fx = ClipFX.factory(.vhs)
        fx.vhs?.noise = 0.9
        p.clips[1].fx = fx
        p.clips[3].fx = ClipFX.factory(.mosaic)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[1].id

        model.startPick(.fx)
        XCTAssertEqual(model.pick?.source, p.clips[1].id)
        model.togglePick(p.clips[1].id)   // the source itself can't be picked
        model.togglePick(p.clips[2].id)
        XCTAssertEqual(model.pick?.picked, [p.clips[2].id])
        model.finishPick(apply: true)

        XCTAssertNil(model.pick)
        XCTAssertEqual(model.project.clips[2].fx, fx)
        XCTAssertNil(model.project.clips[0].fx)
        XCTAssertEqual(model.project.clips[3].fx?.kind, .mosaic)

        // one undo step takes it back off
        model.undo()
        XCTAssertNil(model.project.clips[2].fx)
    }

    func testAllClipsGivesEveryClipTheEffect() async throws {
        var p = Project(name: "FX all")
        let c = try await stillClip()
        p.clips = (0..<3).map { _ in var n = c; n.id = UUID(); return n }
        let fx = ClipFX.factory(.cameraShake)
        p.clips[0].fx = fx
        p.clips[2].fx = ClipFX.factory(.dropShadow)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id

        model.applyToAll(.fx)
        for i in 0..<3 { XCTAssertEqual(model.project.clips[i].fx, fx) }
        model.undo()
        XCTAssertNil(model.project.clips[1].fx)
        XCTAssertEqual(model.project.clips[2].fx?.kind, .dropShadow)
    }
}
