import XCTest
@testable import Bombocut

final class CatchingTests: XCTestCase {
    private typealias T = TimelineSnap.Target

    /// Footage in 24 frames a second: its edges lie between the frames of the video.
    func testExactlyOnTheEdgeOfAClip() {
        let edge = 7 + 1.0 / 24, all = [T(t: edge, clip: true), T(t: edge + 0.08, clip: false)]
        // both are near: the clip pulls more
        let c = Catching.nearest([edge + 0.04], all, px: 80)!
        XCTAssertEqual(edge + 0.04 + c.by, edge, accuracy: 1e-12)
        XCTAssertEqual(c.at, edge)
        // with its end
        let e = Catching.nearest([3, 7.1], [T(t: edge, clip: true)], px: 80)!
        XCTAssertEqual(7.1 + e.by, edge, accuracy: 1e-12)
        XCTAssertNil(Catching.nearest([8], all, px: 80))
        // a clip catches from 12 points away, other things from 8
        XCTAssertNotNil(Catching.nearest([10.1], [T(t: 10, clip: true)], px: 100))
        XCTAssertNil(Catching.nearest([10.1], [T(t: 10, clip: false)], px: 100))
    }

    /// The playhead on the first frame after a cut means the cut.
    func testThePlayheadOnACut() {
        let cut = 7.01, frame = (cut * 30).rounded(.up) / 30
        let t = T(t: TimelineSnap.playhead(frame, clipEdges: [0, cut], fps: 30), clip: false, at: frame)
        let c = Catching.nearest([frame + 0.01], [t], px: 100)!
        XCTAssertEqual(frame + 0.01 + c.by, cut, accuracy: 1e-12)
    }

    func testWithoutSnapping() {
        let grid: (Double) -> Double = { ($0 * 25).rounded() / 25 }, edge = 5.0137
        XCTAssertEqual(2 + Catching.free([2, 4], by: 3.0131, edges: [edge], grid: grid), edge, accuracy: 1e-9)
        XCTAssertEqual(4 + Catching.free([2, 4], by: 1.0131, edges: [edge], grid: grid), edge, accuracy: 1e-9)
        XCTAssertEqual(2 + Catching.free([2, 4], by: 3.3, edges: [edge], grid: grid), 5.32, accuracy: 1e-9)
    }
}
