import XCTest
import UIKit
@testable import Bombocut

/// Mac, block 28 (Krystof 2026-12-02): the wheel over the timeline by the keys held.
final class WheelActionTests: XCTestCase {
    func testNoKeyMovesTheRowsUpAndDown() {
        XCTAssertEqual(WheelAction.mac(dx: 0, dy: 5, mods: []), .rows(5))
    }

    func testSidewaysMovesAlongTheTimeline() {
        // side wheel of a mouse, trackpad to the side
        XCTAssertEqual(WheelAction.mac(dx: -8, dy: 1, mods: []), .pan(-8))
    }

    func testShiftIsTheRowHeight() {
        XCTAssertEqual(WheelAction.mac(dx: 0, dy: 4, mods: [.shift]), .rowHeight(4))
        // macOS sends Shift + mouse wheel as a sideways scroll: it still changes the height
        XCTAssertEqual(WheelAction.mac(dx: 6, dy: 0, mods: [.shift]), .rowHeight(6))
    }

    func testOptionAndCommandZoom() {
        XCTAssertEqual(WheelAction.mac(dx: 0, dy: -3, mods: [.alternate]), .zoom(-3))
        XCTAssertEqual(WheelAction.mac(dx: 0, dy: 2, mods: [.command]), .zoom(2))
    }

    func testControlPans() {
        XCTAssertEqual(WheelAction.mac(dx: 0, dy: 7, mods: [.control]), .pan(7))
    }

    func testNothingMovedDoesNothing() {
        XCTAssertNil(WheelAction.mac(dx: 0, dy: 0, mods: []))
        XCTAssertNil(WheelAction.mac(dx: 0, dy: 0, mods: [.shift]))
    }
}
