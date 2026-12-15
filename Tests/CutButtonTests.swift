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

    func testEdgeOfClosedStackIsTheStacks() {
        var p = project([3, 3, 3])
        p.stacks = [ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])]
        XCTAssertEqual(p.edgeOwner(start: true), .clip(0))
        XCTAssertEqual(p.edgeOwner(start: false), .stack(0))
        XCTAssertFalse(p.edgeButtons(pxPerSec: 50)[1].hasTransition)
        p.stacks[0].anim.outAnim = .fade
        XCTAssertTrue(p.edgeButtons(pxPerSec: 50)[1].hasTransition)
        p.stacks[0].open = true
        XCTAssertEqual(p.edgeOwner(start: false), .clip(2))
    }

    // MARK: only a clean tap (Krystof, 1.5)

    func testCleanTapOnly() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        func tap(after: Double = 0.1, moved: Double = 0, touches: Int = 1, settled: Date? = nil, busy: Bool = false) -> Bool {
            CleanTap.accepts(down: t0, up: t0.addingTimeInterval(after), moved: moved, touches: touches, settled: settled, busy: busy)
        }
        XCTAssertTrue(tap())
        // held too long, moved (a scrub), two fingers (a pinch)
        XCTAssertFalse(tap(after: 0.6))
        XCTAssertFalse(tap(moved: 20))
        XCTAssertFalse(tap(touches: 2))
        // the timeline is scrolling, flinging or zooming: the touch only stops it
        XCTAssertFalse(tap(busy: true))
        // right after the timeline moved: no; a moment later: yes
        XCTAssertFalse(tap(settled: t0.addingTimeInterval(-0.1)))
        XCTAssertTrue(tap(settled: t0.addingTimeInterval(-1)))
        // it moved while the finger was down
        XCTAssertFalse(tap(settled: t0.addingTimeInterval(0.05)))
    }
}
