import XCTest
@testable import Bombocut

/// Texts, pictures and videos in a Stack (STK-01): who may join, who drops out, moving with the Stack, saving.
final class StackLayerTests: XCTestCase {
    private func clip(_ length: Double) -> Clip { Clip(mediaFile: "a.mp4", sourceDuration: length) }

    private func text(_ start: Double, _ length: Double) -> Overlay {
        Overlay(kind: .text("hi"), start: start, duration: length)
    }

    /// Clips 2 + 3 + 4 + 1 s; the Stack holds the middle two (timeline 2...9).
    private func project() -> Project {
        var p = Project(name: "t")
        p.clips = [clip(2), clip(3), clip(4), clip(1)]
        p.stacks = [ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])]
        p.cleanStacks()
        return p
    }

    func testOnlyLayersOverTheClipsFit() {
        let p = project()
        let st = p.stacks[0]
        XCTAssertTrue(p.layerFits(text(3, 1), in: st))
        XCTAssertTrue(p.layerFits(text(0, 2.05), in: st))        // reaches in by more than a frame
        XCTAssertFalse(p.layerFits(text(0, 2.01), in: st))       // less than a frame over it
        XCTAssertFalse(p.layerFits(text(9, 1), in: st))          // right after it
        XCTAssertTrue(p.layerFits(text(8.9, 3), in: st))
    }

    func testCleanDropsLayersThatLeftOrAreGone() {
        var p = project()
        let a = text(3, 1), b = text(0, 1), c = text(5, 1)
        p.overlays = [a, b, c]
        p.stacks[0].layerIDs = [a.id, b.id, c.id, UUID()]
        p.cleanStacks()
        XCTAssertEqual(p.stacks[0].layerIDs, [a.id, c.id])      // b doesn't sit over it, the unknown one is gone
        // a layer is in one Stack only
        p.clips.append(clip(2))
        p.clips.append(clip(2))
        var second = ClipStack(clipIDs: [p.clips[4].id, p.clips[5].id])
        second.layerIDs = [a.id]
        p.stacks.append(second)
        p.cleanStacks()
        XCTAssertEqual(p.stacks[0].layerIDs, [a.id, c.id])
        XCTAssertEqual(p.stacks[1].layerIDs, [])
    }

    func testLayersMoveWithTheStack() {
        let p = project()
        var before = p
        let member = text(3, 1), other = text(0.5, 1)
        before.overlays = [member, other]
        before.stacks[0].layerIDs = [member.id]
        // the Stack dragged to the front: its clips first
        var after = before
        after.clips = [before.clips[1], before.clips[2], before.clips[0], before.clips[3]]
        after.overlays = Captions.remapOverlays(after.overlays, from: before, to: after)
        after.followStacks(from: before)
        after.cleanStacks()
        let m = after.overlays.first { $0.id == member.id }!
        let o = after.overlays.first { $0.id == other.id }!
        XCTAssertEqual(m.start, 1, accuracy: 1e-3)                 // 1 s into the Stack, as before
        XCTAssertEqual(o.start, 7.5, accuracy: 1e-2)               // follows its own footage (the first clip, now at 7)
        XCTAssertEqual(after.stacks[0].layerIDs, [member.id])
    }

    func testLayerStartingBeforeTheStackKeepsItsDistance() {
        let p = project()
        var before = p
        let member = text(1.5, 2)                                  // starts on the clip before the Stack
        before.overlays = [member]
        before.stacks[0].layerIDs = [member.id]
        var after = before
        after.clips.insert(clip(5), at: 0)                         // 5 s more in front: the Stack moves to 7
        after.overlays = Captions.remapOverlays(after.overlays, from: before, to: after)
        after.followStacks(from: before)
        XCTAssertEqual(after.overlays[0].start, 6.5, accuracy: 1e-3)
    }

    func testSavedOnlyWhenThere() throws {
        var p = project()
        let data = try JSONEncoder().encode(p)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("layerIDs"))
        let a = text(3, 1)
        p.overlays = [a]
        p.stacks[0].layerIDs = [a.id]
        let q = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(q.stacks[0].layerIDs, [a.id])
        XCTAssertEqual(q.stacks[0].clipIDs, p.stacks[0].clipIDs)
    }
}
