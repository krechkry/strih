import XCTest
@testable import Bombocut

/// Mac: a click on the timeline puts the playhead on the time under the mouse (docs/mac.md block 21, 2026-11-30).
@MainActor
final class MouseScrubTests: XCTestCase {
    func testTimeUnderTheMouse() {
        // 50 points per second, 300 points of room before time 0
        XCTAssertEqual(TimelineView.mouseTime(atContentX: 300, lead: 300, pxPerSec: 50, duration: 20), 0, accuracy: 1e-9)
        XCTAssertEqual(TimelineView.mouseTime(atContentX: 425, lead: 300, pxPerSec: 50, duration: 20), 2.5, accuracy: 1e-9)
    }

    func testStaysInsideTheProject() {
        // left of the start and right of the end land on the first and last frame time
        XCTAssertEqual(TimelineView.mouseTime(atContentX: 10, lead: 300, pxPerSec: 50, duration: 20), 0)
        XCTAssertEqual(TimelineView.mouseTime(atContentX: 5000, lead: 300, pxPerSec: 50, duration: 20), 20)
        // an empty project never gives a negative time
        XCTAssertEqual(TimelineView.mouseTime(atContentX: 500, lead: 300, pxPerSec: 50, duration: 0), 0)
    }

    func testZeroZoomDoesNotBlowUp() {
        XCTAssertEqual(TimelineView.mouseTime(atContentX: 301, lead: 300, pxPerSec: 0, duration: 20), 20)
    }
}
