import XCTest
@testable import Bombocut

/// Holding clips and their edges in the timeline (inbox 2026-12-23).
final class TimelineMovesTests: XCTestCase {
    /// Where the first or second of clips this wide lands after moving by `dx`.
    private func slot(_ widths: [CGFloat], held: Int, dx: CGFloat) -> Int {
        var others = widths
        others.remove(at: held)
        return ClipMove.slot(left: widths[..<held].reduce(0, +) + dx, units: others.map { (1, $0) })
    }

    func testAHeldClipSwapsAtTheNeighboursMiddle() {
        for widths in [[100, 100, 100], [300, 40, 100], [40, 300, 40]] as [[CGFloat]] {
            for k in 0..<3 {
                // held still or trembling: it stays
                for dx in [-3, 0, 3] as [CGFloat] { XCTAssertEqual(slot(widths, held: k, dx: dx), k, "\(widths) \(k) \(dx)") }
                if k < 2 {
                    XCTAssertEqual(slot(widths, held: k, dx: widths[k + 1] / 2 - 1), k)
                    XCTAssertEqual(slot(widths, held: k, dx: widths[k + 1] / 2 + 1), k + 1)
                }
                if k > 0 {
                    XCTAssertEqual(slot(widths, held: k, dx: -widths[k - 1] / 2 + 1), k)
                    XCTAssertEqual(slot(widths, held: k, dx: -widths[k - 1] / 2 - 1), k - 1)
                }
            }
        }
    }

    /// A closed Stack of two is passed as one.
    func testAClosedStackIsOneUnit() {
        let units: [(count: Int, width: CGFloat)] = [(2, 200), (1, 100)]
        XCTAssertEqual(ClipMove.slot(left: 90, units: units), 0)
        XCTAssertEqual(ClipMove.slot(left: 110, units: units), 2)
        XCTAssertEqual(ClipMove.slot(left: 260, units: units), 3)
    }

    func testAnEdgeGrabbedAtTheSideDoesNotRunAway() {
        // came down 20 points from the right side: still, and going to the middle, nothing slides
        var p = EdgePush()
        XCTAssertEqual(p.push(380, width: 400), 0)
        XCTAssertEqual(p.push(382, width: 400), 0)
        XCTAssertEqual(p.push(370, width: 400), 0)
        // heading out it does, faster the closer
        XCTAssertGreaterThan(p.push(376, width: 400), 0)
        XCTAssertEqual(p.push(400, width: 400), 1, accuracy: 0.001)
        XCTAssertEqual(p.push(200, width: 400), 0)
        // left side alike
        var l = EdgePush()
        XCTAssertEqual(l.push(20, width: 400), 0)
        XCTAssertLessThan(l.push(14, width: 400), 0)
        // from the middle: as before
        var m = EdgePush()
        XCTAssertEqual(m.push(200, width: 400), 0)
        XCTAssertGreaterThan(m.push(360, width: 400), 0)
        // at the very side there is nowhere further to head
        var e = EdgePush()
        XCTAssertGreaterThan(e.push(399, width: 400), 0)
    }
}
