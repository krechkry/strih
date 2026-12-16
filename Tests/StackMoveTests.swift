import UIKit
import XCTest
@testable import Bombocut

/// A clip already in a Stack put into another Stack, and Add to stack (iOS 1.5 24, Krystof 2026-12-15).
@MainActor
final class StackMoveTests: XCTestCase {
    private func clips(_ n: Int) -> [Clip] {
        (0..<n).map { _ in Clip(mediaFile: "a.mov", sourceDuration: 2) }
    }

    /// Clips out of the middle of a Stack: the rest splits in two Stacks with the same look, nothing is in two.
    func testMovingClipsOutOfTheMiddleSplitsTheOldStack() {
        var p = Project(name: "move")
        p.clips = clips(5)
        var a = ClipStack(clipIDs: p.clips[0...3].map(\.id))
        a.fxs = [ClipFX.factory(.vhs)]
        a.keyframes = [Keyframe(t: 1, look: Look()), Keyframe(t: 7, look: Look())]
        p.stacks = [a]
        let b = ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])
        p.putStack(b)

        XCTAssertEqual(p.stacks.count, 3)
        var seen = Set<UUID>()
        for s in p.stacks { for id in s.clipIDs { XCTAssertTrue(seen.insert(id).inserted, "a clip in two Stacks") } }
        XCTAssertEqual(p.stacks.first { $0.id == b.id }?.clipIDs, [p.clips[1].id, p.clips[2].id])
        XCTAssertEqual(p.stack(of: p.clips[0].id)?.id, a.id)
        let back = p.stack(of: p.clips[3].id)
        XCTAssertNotNil(back)
        XCTAssertNotEqual(back?.id, a.id)
        XCTAssertEqual(back?.fxs.map(\.kind), [.vhs])          // the same look
        XCTAssertEqual(back?.keyframes.last?.t ?? 0, 1, accuracy: 1e-6)   // keyframe at 7 s, its part starts at 6 s
        XCTAssertNil(p.stack(of: p.clips[4].id))
    }

    /// The new Stack takes the whole old one: the old one goes.
    func testAStackLeftWithNoClipsGoes() {
        var p = Project(name: "all")
        p.clips = clips(3)
        p.stacks = [ClipStack(clipIDs: [p.clips[0].id, p.clips[1].id])]
        p.putStack(ClipStack(clipIDs: p.clips.map(\.id)))
        XCTAssertEqual(p.stacks.count, 1)
        XCTAssertEqual(p.stacks[0].clipIDs, p.clips.map(\.id))
    }

    /// Before 1.5 24 the old Stack took the clip back and the new one vanished; now it moves, one undo step.
    func testStackingAClipFromAnotherStackMovesIt() {
        var p = Project(name: "stack again")
        p.clips = clips(4)
        p.stacks = [ClipStack(clipIDs: [p.clips[0].id, p.clips[1].id])]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.stackClips([p.clips[1].id, p.clips[2].id])
        // the old Stack holds one clip and has no look: it dissolves
        XCTAssertEqual(model.project.stacks.count, 1)
        XCTAssertNil(model.project.stack(of: p.clips[0].id))
        XCTAssertEqual(model.project.stack(of: p.clips[1].id)?.clipIDs, [p.clips[1].id, p.clips[2].id])
        model.undo()
        XCTAssertEqual(model.project.stacks.count, 1)
        XCTAssertEqual(model.project.stacks[0].clipIDs, [p.clips[0].id, p.clips[1].id])
        model.redo()
        XCTAssertEqual(model.project.stacks.count, 1)
    }

    /// An old Stack with a look keeps working with the one clip that is left, nothing it did is lost.
    func testAnOldStackWithALookKeepsItsLastClip() {
        var p = Project(name: "look")
        p.clips = clips(3)
        var a = ClipStack(clipIDs: [p.clips[0].id, p.clips[1].id])
        a.fxs = [ClipFX.factory(.vhs)]
        p.stacks = [a]
        p.putStack(ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id]))
        XCTAssertEqual(p.stacks.count, 2)
        XCTAssertEqual(p.stack(of: p.clips[0].id)?.id, a.id)
        XCTAssertEqual(p.stack(of: p.clips[0].id)?.fxs.map(\.kind), [.vhs])
    }

    /// A Stack of layers that gives one of its two layers to another Stack and has no look dissolves.
    func testALayerStackLeftWithOneLayerDissolves() {
        var p = Project(name: "layers")
        p.clips = clips(1)
        let l = (0..<3).map { _ in Overlay(kind: .text("x"), start: 0, duration: 2) }
        p.overlays = l
        var old = ClipStack(clipIDs: [])
        old.layerIDs = [l[0].id, l[1].id]
        p.stacks = [old]
        var new = ClipStack(clipIDs: [])
        new.layerIDs = [l[1].id, l[2].id]
        p.putStack(new)
        XCTAssertEqual(p.stacks.count, 1)
        XCTAssertEqual(p.stacks[0].layerIDs, [l[1].id, l[2].id])
    }

    /// Add to stack: the nearest Stack takes the clip (and the clips between), keyframes stay on their moments.
    func testAddToStack() {
        var p = Project(name: "add")
        p.clips = clips(5)
        var st = ClipStack(clipIDs: [p.clips[2].id])
        st.keyframes = [Keyframe(t: 0.5, look: Look())]
        p.stacks = [st]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }

        model.selectedClipID = p.clips[4].id
        XCTAssertEqual(model.addToStackTarget?.id, st.id)
        model.addSelectedToStack()
        XCTAssertEqual(model.project.stacks.count, 1)
        XCTAssertEqual(model.project.stacks[0].clipIDs, p.clips[2...4].map(\.id))   // clip 3 joins too
        XCTAssertEqual(model.selectedStackID, st.id)

        model.selectedClipID = p.clips[1].id
        model.addSelectedToStack()
        XCTAssertEqual(model.project.stacks[0].clipIDs, p.clips[1...4].map(\.id))
        // the Stack starts 2 s earlier now: its keyframe moves to 2.5 s of Stack time (the same moment)
        XCTAssertEqual(model.project.stacks[0].keyframes[0].t, 2.5, accuracy: 1e-6)
        model.undo()
        XCTAssertEqual(model.project.stacks[0].clipIDs, p.clips[2...4].map(\.id))

        // a clip inside the only Stack has nowhere to go
        model.selectedStackID = nil
        model.selectedClipID = p.clips[3].id
        XCTAssertNil(model.addToStackTarget)
    }
}
