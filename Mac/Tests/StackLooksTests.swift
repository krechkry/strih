import XCTest
@testable import Bombocut

/// A whole Stack looks and moves by keyframes like a clip does.
final class StackLooksTests: XCTestCase {
    private func start() -> (Project, UUID) {
        var p = EditTests.doc().project
        let s = ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])
        p.stacks = [s]
        return (p, s.id)
    }

    func testALookGoesOnTheStackNotOnItsClips() {
        var (p, id) = start()
        let clips = p.clips
        p.eachLook([id]) { l in
            l.opacity = 0.4
            l.transform.scale = 2
            l.volume = 0.5
            l.filter = LookFilter(id: "x")
            l.key = ChromaKey()
            l.autoZoom = AutoZoom()
        }
        XCTAssertEqual(p.clips, clips)
        let s = p.stacks[0]
        XCTAssertEqual([s.opacity, s.transform.scale, s.volume], [0.4, 2, 0.5])
        XCTAssertNotNil(s.filter); XCTAssertNotNil(s.key); XCTAssertNotNil(s.autoZoom)
        XCTAssertEqual(p.looks([id]).map(\.opacity), [0.4])
        XCTAssertEqual(p.looks([id, p.clips[0].id]).count, 2)
    }

    func testKeyframes() {
        var (p, id) = start()
        let a = UUID(), b = UUID()
        p.addKey(id, at: 12, key: a)
        p.addKey(id, at: 20, key: b)
        XCTAssertEqual(p.stacks[0].keyframes.map(\.t), [2, 10])
        XCTAssertEqual(p.keyMarks(id).map(\.at), [12, 20])
        XCTAssertTrue(p.hasKeys(id))
        // changed at one of them, and where there is none a new one comes
        p.eachLook([id], at: 20) { $0.transform.scale = 3 }
        XCTAssertEqual(p.looks([id], at: 12).first!.transform.scale, 1, accuracy: 0.001)
        XCTAssertEqual(p.looks([id], at: 20).first!.transform.scale, 3, accuracy: 0.001)
        p.eachLook([id], at: 16) { $0.opacity = 0.5 }
        XCTAssertEqual(p.stacks[0].keyframes.count, 3)
        // elsewhere all of them change by the same
        p.eachLook([id], at: 5) { $0.transform.x += 0.1 }
        XCTAssertTrue(p.stacks[0].keyframes.allSatisfy { abs($0.look.transform.x - 0.1) < 1e-9 })
        // in the hand: not past its neighbour, not out of the Stack
        XCTAssertEqual(p.marks(of: [a]).map(\.owner), [id])
        p.moveKeys([b], by: 50)
        XCTAssertEqual(p.stacks[0].keyframes.last!.t, 20, accuracy: 0.001)
        p.moveKeys([a], by: -50)
        XCTAssertEqual(p.stacks[0].keyframes.first!.t, 0, accuracy: 0.001)
        p.easeKey(id, a, .linear, nil)
        XCTAssertEqual(p.stacks[0].keyframes[0].ease, .linear)
        // without them it stays as it is seen now
        let now = p.looks([id], at: 25).first!
        p.removeKeys(id, at: 25)
        XCTAssertFalse(p.hasKeys(id))
        XCTAssertEqual(p.stacks[0].transform.scale, now.transform.scale, accuracy: 0.001)
    }

    func testBlurAndEffects() {
        var (p, id) = start()
        p.editStacks([id]) { $0.motionBlurOn = true; $0.motionBlur = 0.7 }
        XCTAssertEqual(p.clips.map(\.stackBlur), [0, 0.7, 0.7], "the footage smears with it")
        // only effects a Stack plays go on it
        let bad = FXKind.allCases.first { !$0.fitsStack }, good = FXKind.allCases.first { $0.fitsStack }!
        p.eachLook([id]) { $0.fxs = [ClipFX(kind: good)] + (bad.map { [ClipFX(kind: $0)] } ?? []) }
        XCTAssertEqual(p.stacks[0].fxs.map(\.kind), [good])
    }
}
