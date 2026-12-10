import AVFoundation
import UIKit
import XCTest
@testable import Bombocut

/// The Transition panel's Apply to: All cuts, or Pick cuts in the timeline (Krystof 2026-12-05). A picked clip
/// gets the transition on the cut in front of it; the first clip has none, so it can't be picked.
@MainActor
final class CutPickTests: XCTestCase {
    private func stillClip() async throws -> Clip {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("cutpick-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 2)
    }

    func testPickCutsGivesTheTransitionOnlyToThePickedCuts() async throws {
        var p = Project(name: "Cut pick")
        let c = try await stillClip()
        p.clips = (0..<5).map { _ in var n = c; n.id = UUID(); return n }
        var look = CutTransition(kind: .fade, duration: 0.6)
        look.style = CutStyle.factory(.flashMask)
        p.clips[2].cut = look
        let before1 = p.clips[1].cut, before3 = p.clips[3].cut, first = p.clips[0].cut
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.transitionCut = 1

        model.startPick(.cut)
        XCTAssertEqual(model.pick?.source, p.clips[2].id)
        model.togglePick(p.clips[0].id)   // no cut in front of the first clip
        model.togglePick(p.clips[4].id)
        XCTAssertEqual(model.pick?.picked, [p.clips[4].id])
        model.setPicked([p.clips[0].id, p.clips[4].id])
        XCTAssertEqual(model.pick?.picked, [p.clips[4].id])
        model.finishPick(apply: true)

        XCTAssertNil(model.pick)
        XCTAssertEqual(model.project.clips[4].cut, look)
        XCTAssertEqual(model.project.clips[2].cut, look)
        XCTAssertEqual(model.project.clips[1].cut, before1)
        XCTAssertEqual(model.project.clips[3].cut, before3)
        XCTAssertEqual(model.project.clips[0].cut, first)

        // the video the player plays has the transition on the picked cuts (1.4.1: they showed only in the timeline)
        await assertBuiltCuts(model, at: [2, 4])

        model.applyCutToAll()
        for i in 1..<5 { XCTAssertEqual(model.project.clips[i].cut, look) }
        await assertBuiltCuts(model, at: [1, 2, 3, 4])
    }

    /// Once the build after the last change is done, the player's video blends two clips with the Flash Mask look
    /// exactly at the cuts in front of `clips` (where each of them starts on the timeline), and nowhere else.
    private func assertBuiltCuts(_ model: EditorModel, at clips: [Int], line: UInt = #line) async {
        await model.pendingBuild?.value
        let ins = (model.player.currentItem?.videoComposition?.instructions ?? []).compactMap { $0 as? ClipInstruction }
        XCTAssertFalse(ins.isEmpty, "the video was built", line: line)
        let starts = ins.compactMap { i -> Double? in
            guard let c = i.cut, c.cut.style?.kind == .flashMask, i.layers.count == 2 else { return nil }
            return c.start
        }
        XCTAssertEqual(starts.count, clips.count, "one transition per picked cut: \(starts)", line: line)
        for k in clips {
            let t = model.project.clipStarts[k]
            XCTAssertTrue(starts.contains { abs($0 - t) < 0.05 }, "transition into clip \(k) at \(t) is in the video", line: line)
        }
    }
}
