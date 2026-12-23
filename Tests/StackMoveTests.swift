import UIKit
import XCTest
@testable import Bombocut

/// A clip already in a Stack put into another Stack (iOS 1.5 24, Krystof 2026-12-15), and what goes in and out
/// of a Stack through its Layers (iOS 1.5.2 33).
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

    /// A clip out of a Stack at 2x is long again: what comes after it moves with its footage (audit 1.5.2: a text and
    /// the captions stayed behind, in the export too).
    func testLeavingASpedUpStackMovesWhatFollows() {
        func start() -> (Project, ClipStack, ClipStack) {
            var p = Project(name: "sped up")
            p.clips = (0..<5).map { Clip(mediaFile: "\($0).mov", sourceDuration: 4) }
            var a = ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])
            a.speed = 2
            let b = ClipStack(clipIDs: [p.clips[3].id, p.clips[4].id])
            p.stacks = [a, b]
            p.syncStackSpeeds()
            p.overlays = [Overlay(kind: .text("Hi"), start: 13, duration: 1)]
            return (p, a, b)
        }
        // through the Stack's Layers
        var (p, a, b) = start()
        XCTAssertEqual(p.clipStarts[4], 12, accuracy: 1e-6)
        var model = EditorModel(project: p, store: ProjectStore(persist: false))
        model.setStackMembers(b.id, [p.clips[2].id, p.clips[3].id, p.clips[4].id])
        XCTAssertEqual(model.project.clipStarts[4], 14, accuracy: 1e-6)
        XCTAssertEqual(model.project.overlays[0].start, 15, accuracy: 0.01, "a second into the last clip, as before")
        model.undo()
        XCTAssertEqual(model.project.overlays[0].start, 13, accuracy: 1e-6, "one undo step")
        model.tearDown()
        // and by a new Stack
        (p, a, b) = start()
        model = EditorModel(project: p, store: ProjectStore(persist: false))
        model.stackClips([p.clips[2].id, p.clips[3].id])
        XCTAssertEqual(model.project.overlays[0].start, 15, accuracy: 0.01)
        model.tearDown()
        _ = a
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
    /// Clips go in and out of a Stack only through its Layers (iOS 1.5.2 33, Krystof 2026-12-22): a clip joins
    /// with the clips between, only an end clip leaves, the keyframes stay on their moments, one undo step.
    func testStackMembersThroughLayers() {
        var p = Project(name: "members")
        p.clips = clips(5)
        var st = ClipStack(clipIDs: [p.clips[2].id])
        st.keyframes = [Keyframe(t: 0.5, look: Look())]
        p.stacks = [st]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }

        model.selectStack(st.id)
        model.startStackLayersPick()
        XCTAssertEqual(model.pick?.picked, [p.clips[2].id])
        model.togglePick(p.clips[4].id)
        XCTAssertEqual(model.pick?.picked, Set(p.clips[2...4].map(\.id)))   // clip 3 joins too
        model.togglePick(p.clips[3].id)                                      // the middle one can't leave
        XCTAssertTrue(model.pick?.picked.contains(p.clips[3].id) == true)
        model.togglePick(p.clips[1].id)
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.stacks.count, 1)
        XCTAssertEqual(model.project.stacks[0].clipIDs, p.clips[1...4].map(\.id))
        XCTAssertEqual(model.selectedStackID, st.id)
        // the Stack starts 2 s earlier now: its keyframe moves to 2.5 s of Stack time (the same moment)
        XCTAssertEqual(model.project.stacks[0].keyframes[0].t, 2.5, accuracy: 1e-6)
        model.undo()
        XCTAssertEqual(model.project.stacks[0].clipIDs, [p.clips[2].id])

        // taking out the first clip: the Stack starts 2 s later, the keyframe stays on its moment
        model.selectStack(st.id)
        model.startStackLayersPick()
        model.togglePick(p.clips[3].id)
        model.togglePick(p.clips[2].id)
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.stacks[0].clipIDs, [p.clips[3].id])
        XCTAssertEqual(model.project.stacks[0].keyframes[0].t, -1.5, accuracy: 1e-6)

        // everything out: nothing to apply (Unstack takes a Stack apart)
        model.selectStack(st.id)
        model.startStackLayersPick()
        model.togglePick(p.clips[3].id)
        XCTAssertEqual(model.pick.map { model.pickIsEnough($0) }, false)
        model.finishPick(apply: false)
    }

    /// A layer joins only over the Stack's clips; one that stops being over them when a clip leaves lets go.
    func testStackLayersFollowTheClips() {
        var p = Project(name: "layers")
        p.clips = clips(3)
        let st = ClipStack(clipIDs: p.clips[0...1].map(\.id))
        p.stacks = [st]
        let early = Overlay(kind: .text("A"), start: 0.2, duration: 1)    // over clip 0
        let late = Overlay(kind: .text("B"), start: 4.5, duration: 1)     // over clip 2 only
        p.overlays = [early, late]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }

        model.selectStack(st.id)
        model.startStackLayersPick()
        model.togglePick(late.id)                       // not over the Stack's clips
        XCTAssertFalse(model.pick?.picked.contains(late.id) == true)
        model.togglePick(early.id)
        model.togglePick(p.clips[2].id)                 // now it is
        model.togglePick(late.id)
        XCTAssertTrue(model.pick?.picked.contains(late.id) == true)
        model.togglePick(p.clips[0].id)                 // clip 0 leaves: the text over it lets go
        XCTAssertFalse(model.pick?.picked.contains(early.id) == true)
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.stacks[0].clipIDs, p.clips[1...2].map(\.id))
        XCTAssertEqual(model.project.stacks[0].layerIDs, [late.id])
    }

    /// A Stack with its own speed that gets another clip in front, or gives one up at an end and takes one at the
    /// other: its keyframes and layers stay on their moments, and so does everything after it.
    func testMembersOfAFastStackKeepTheirPlace() {
        var p = Project(name: "fast")
        p.clips = (0..<4).map { Clip(mediaFile: "\($0).mov", sourceDuration: 4) }
        var st = ClipStack(clipIDs: [p.clips[2].id])
        st.speed = 2
        st.keyframes = [Keyframe(t: 0.5, look: Look())]                    // 1 s into the third clip
        let mine = Overlay(kind: .text("A"), start: 9.6, duration: 0.4)   // 3.2 s into the third clip
        let after = Overlay(kind: .text("B"), start: 11, duration: 1)     // 1 s into the fourth
        p.overlays = [mine, after]
        st.layerIDs = [mine.id]
        p.stacks = [st]
        p.cleanStacks()
        func start(_ q: Project, _ o: Overlay) -> Double { q.overlays.first { $0.id == o.id }!.start }
        XCTAssertEqual(p.clipStarts, [0, 4, 8, 10])

        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.setStackMembers(st.id, [p.clips[1].id, p.clips[2].id, mine.id])
        XCTAssertEqual(model.project.clipStarts, [0, 4, 6, 8])
        XCTAssertEqual(model.project.stacks[0].keyframes[0].t, 2.5, accuracy: 1e-6)
        XCTAssertEqual(model.project.stacks[0].layerIDs, [mine.id])
        XCTAssertEqual(start(model.project, mine), 7.6, accuracy: 0.01)
        XCTAssertEqual(start(model.project, after), 9, accuracy: 0.01)

        // the second clip out, the fourth in: as long as before, but not the same Stack moved
        model.setStackMembers(st.id, [p.clips[2].id, p.clips[3].id, mine.id])
        XCTAssertEqual(model.project.clipStarts, [0, 4, 8, 10])
        XCTAssertEqual(model.project.stacks[0].keyframes[0].t, 0.5, accuracy: 1e-6)
        XCTAssertEqual(model.project.stacks[0].layerIDs, [mine.id])
        XCTAssertEqual(start(model.project, mine), 9.6, accuracy: 0.01)
        XCTAssertEqual(start(model.project, after), 10.5, accuracy: 0.01)
    }

    /// Its own volume and fades change no times: nothing moves.
    func testMembersOfAQuietStackMoveNothing() {
        var p = Project(name: "quiet")
        p.clips = (0..<4).map { Clip(mediaFile: "\($0).mov", sourceDuration: 4) }
        var st = ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])
        st.volume = 0.5
        st.fadeIn = 1
        let mine = Overlay(kind: .text("A"), start: 8.5, duration: 1)
        p.overlays = [mine]
        st.layerIDs = [mine.id]
        p.stacks = [st]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.setStackMembers(st.id, [p.clips[2].id, p.clips[3].id, mine.id])
        XCTAssertEqual(model.project.overlays[0].start, 8.5, accuracy: 1e-6)
        XCTAssertEqual(model.project.stacks[0].layerIDs, [mine.id])
    }
}
