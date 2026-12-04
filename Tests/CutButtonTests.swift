import XCTest
@testable import Bombocut

/// The round transition buttons on the cuts of the main track.
final class CutButtonTests: XCTestCase {
    private func project(_ durations: [Double]) -> Project {
        var p = Project(name: "Cuts")
        p.clips = durations.enumerated().map { Clip(mediaFile: "c\($0.offset).mp4", sourceDuration: $0.element) }
        return p
    }

    func testOneButtonPerPairOfNeighbours() {
        XCTAssertEqual(project([]).cutButtons(pxPerSec: 50), [])
        XCTAssertEqual(project([3]).cutButtons(pxPerSec: 50), [])
        let p = project([3, 3, 3, 3])
        XCTAssertEqual(p.cutButtons(pxPerSec: 50).map(\.cut), [0, 1, 2])
    }

    func testGreyWithoutTransitionWhiteWithOne() {
        var p = project([3, 3, 3])
        p.clips[2].cut = CutTransition(kind: .slideLeft, duration: 0.4)
        let b = p.cutButtons(pxPerSec: 50)
        XCTAssertEqual(b, [CutButton(cut: 0, hasTransition: false), CutButton(cut: 1, hasTransition: true)])
    }

    func testAddsDefaultCrossfadeOnlyOnPlainCut() {
        var p = project([3, 3])
        XCTAssertTrue(p.addDefaultTransition(cut: 0, length: 0.7))
        XCTAssertEqual(p.clips[1].cut?.kind, .fade)
        XCTAssertEqual(p.clips[1].cut?.duration, 0.7)
        XCTAssertNil(p.clips[0].cut)
        XCTAssertTrue(p.cutButtons(pxPerSec: 50)[0].hasTransition)
        // already one there: left alone
        p.clips[1].cut = CutTransition(kind: .zoomIn, duration: 0.3)
        XCTAssertFalse(p.addDefaultTransition(cut: 0, length: 0.7))
        XCTAssertEqual(p.clips[1].cut?.kind, .zoomIn)
        // no such cut
        XCTAssertFalse(p.addDefaultTransition(cut: 1, length: 0.7))
        XCTAssertFalse(p.addDefaultTransition(cut: -1, length: 0.7))
    }

    func testNarrowClipsGetNoButtons() {
        let p = project([3, 0.5, 3, 3])
        // 0.5 s at 50 pt/s = 25 pt: too narrow, both of its cuts lose the button
        XCTAssertEqual(p.cutButtons(pxPerSec: 50).map(\.cut), [2])
        // zoomed in it is wide enough again
        XCTAssertEqual(p.cutButtons(pxPerSec: 200).map(\.cut), [0, 1, 2])
        // zoomed far out: none
        XCTAssertEqual(p.cutButtons(pxPerSec: 5).map(\.cut), [])
    }

    func testClosedStackIsOneClip() {
        var p = project([3, 3, 3, 3])
        p.stacks = [ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])]
        // into the Stack and out of it: yes; between its own clips: no
        XCTAssertEqual(p.cutButtons(pxPerSec: 50).map(\.cut), [0, 2])
        p.stacks[0].open = true
        XCTAssertEqual(p.cutButtons(pxPerSec: 50).map(\.cut), [0, 1, 2])
    }

    // MARK: half buttons on the video's start and end

    func testEdgeButtonsOnBothEnds() {
        XCTAssertEqual(project([]).edgeButtons(pxPerSec: 50), [])
        XCTAssertEqual(project([3]).edgeButtons(pxPerSec: 50),
                       [EdgeButton(start: true, hasTransition: false), EdgeButton(start: false, hasTransition: false)])
        var p = project([3, 3, 3])
        p.clips[0].anim.inAnim = .fade
        XCTAssertEqual(p.edgeButtons(pxPerSec: 50),
                       [EdgeButton(start: true, hasTransition: true), EdgeButton(start: false, hasTransition: false)])
        // a middle clip's way in does not count
        p.clips[0].anim.inAnim = .none
        p.clips[1].anim.inAnim = .fade
        XCTAssertFalse(p.edgeButtons(pxPerSec: 50)[0].hasTransition)
        // a narrow last clip: no half button there
        XCTAssertEqual(project([3, 0.5]).edgeButtons(pxPerSec: 50).map(\.start), [true])
    }

    func testAddsFadeFromAndToBlack() {
        var p = project([3, 3])
        XCTAssertTrue(p.addDefaultEdgeTransition(start: true, length: 0.6))
        XCTAssertEqual(p.clips[0].anim.inAnim, .fade)
        XCTAssertEqual(p.clips[0].anim.inDur, 0.6)
        XCTAssertEqual(p.clips[0].anim.outAnim, .none)
        XCTAssertFalse(p.addDefaultEdgeTransition(start: true, length: 0.6))
        XCTAssertTrue(p.addDefaultEdgeTransition(start: false, length: 0.5))
        XCTAssertEqual(p.clips[1].anim.outAnim, .fade)
        XCTAssertEqual(p.clips[1].anim.outDur, 0.5)
        XCTAssertEqual(p.clips[1].anim.inAnim, .none)
    }

    func testEdgeOfClosedStackIsTheStacks() {
        var p = project([3, 3, 3])
        p.stacks = [ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])]
        XCTAssertEqual(p.edgeOwner(start: true), .clip(0))
        XCTAssertEqual(p.edgeOwner(start: false), .stack(0))
        XCTAssertTrue(p.addDefaultEdgeTransition(start: false, length: 0.5))
        XCTAssertEqual(p.stacks[0].anim.outAnim, .fade)
        XCTAssertEqual(p.clips[2].anim.outAnim, .none)
        XCTAssertTrue(p.edgeButtons(pxPerSec: 50)[1].hasTransition)
        p.stacks[0].open = true
        XCTAssertEqual(p.edgeOwner(start: false), .clip(2))
    }
}
