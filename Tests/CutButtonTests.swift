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
}
