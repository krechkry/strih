import XCTest
import SwiftUI
@testable import Bombocut

/// The drawn icon of Open stack (Krystof 2026-12-24) has to sit in the bar like Apple's symbols around it.
final class StackIconTests: XCTestCase {
    func testOpenStackFillsTheBoxOfApplesSymbolAndStaysInIt() {
        for bold in [false, true] {
            let box = CGRect(origin: .zero, size: OpenStackShape.box)
            let ink = OpenStackShape(bold: bold).path(in: box).boundingRect
            XCTAssertTrue(box.contains(ink), "\(ink)")
            XCTAssertGreaterThan(ink.width, 20)
            // the layers under the lid end where they do in the Stack icon
            XCTAssertEqual(ink.maxY, 25.6, accuracy: 0.6)
        }
    }

    /// The right side of the lid is up: there is a gap between it and the layer under it.
    func testTheLidIsOpenOnItsRightSide() {
        let icon = OpenStackShape().path(in: CGRect(origin: .zero, size: OpenStackShape.box))
        // where the right corner of the closed lid would lie
        XCTAssertFalse(icon.contains(CGPoint(x: 21.9, y: 9.9)))
        // the left one lies
        XCTAssertTrue(icon.contains(CGPoint(x: 3.0, y: 9.9)))
    }
}
