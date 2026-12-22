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
        // a real finger (1.5.2): rolls a few points and rests a moment, still a tap
        XCTAssertTrue(tap(after: 0.4, moved: 10))
        XCTAssertFalse(tap(moved: 13))
        XCTAssertFalse(tap(touches: 2))
        // the timeline is scrolling, flinging or zooming: the touch only stops it
        XCTAssertFalse(tap(busy: true))
        // right after the timeline moved: no; a moment later: yes
        XCTAssertFalse(tap(settled: t0.addingTimeInterval(-0.1)))
        XCTAssertTrue(tap(settled: t0.addingTimeInterval(-1)))
        // it moved while the finger was down
        XCTAssertFalse(tap(settled: t0.addingTimeInterval(0.05)))
        // stopped a quarter second before the finger came down: a tap (1.5.2, was 0.3 s)
        XCTAssertTrue(tap(settled: t0.addingTimeInterval(-0.25)))
    }

    /// A finger resting on the timeline (.tracking, every tap starts one) is not the timeline moving (1.5.2:
    /// counting it threw away almost every tap); scrolling, a fling and an animated jump are.
    func testOnlyRealScrollingMoves() {
        XCTAssertFalse(CleanTap.moves(.idle))
        XCTAssertFalse(CleanTap.moves(.tracking))
        XCTAssertTrue(CleanTap.moves(.interacting))
        XCTAssertTrue(CleanTap.moves(.decelerating))
        XCTAssertTrue(CleanTap.moves(.animating))
    }

    // MARK: tap area (1.5.2)

    func testTapAreaZoomedIn() {
        // far apart: 30 to each side (60 wide, at least Apple's 44)
        let r = CutButtons.reaches([100, 400, 900])
        XCTAssertEqual(r[1].left, 30); XCTAssertEqual(r[1].right, 30)
        // nothing past the first / last (the empty room before and after the video): 30 too
        XCTAssertEqual(r[0].left, 30); XCTAssertEqual(r[2].right, 30)
        XCTAssertGreaterThanOrEqual(r[1].left + r[1].right, 44)
    }

    func testTapAreasSplitBetweenNeighbours() {
        // never overlapping, any order of the centers
        let xs: [Double] = [300, 0, 44, 100, 160]
        let r = CutButtons.reaches(xs)
        let spans = zip(xs, r).map { ($0 - $1.left, $0 + $1.right) }.sorted { $0.0 < $1.0 }
        for i in 1..<spans.count { XCTAssertLessThanOrEqual(spans[i - 1].1, spans[i].0 + 1e-9) }
        // 44 apart (the narrowest clip that has buttons): 19 each, as wide as before 1.5.2, 6 left for the clip
        XCTAssertEqual(CutButtons.reach(gap: 44), 19)
        // 56 apart: 20 each, 16 of the clip stays free for selecting it
        XCTAssertEqual(CutButtons.reach(gap: 56), 20)
        // close together: never past half the gap
        XCTAssertEqual(CutButtons.reach(gap: 20), 10)
        XCTAssertEqual(CutButtons.reach(gap: 76), 30)
        XCTAssertEqual(CutButtons.reach(gap: 500), 30)
    }
}
