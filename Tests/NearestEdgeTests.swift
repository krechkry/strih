import XCTest
@testable import Bombocut

/// Selecting a clip, layer, sound, caption line or Stack away from the playhead: the playhead goes to the nearer
/// edge (Krystof 2026-12-13: a layer picked while the playhead is after it used to send it back to its start).
final class NearestEdgeTests: XCTestCase {
    func testInsideStays() {
        XCTAssertNil(EditorModel.nearestEdge(5, start: 4, end: 6))
        XCTAssertNil(EditorModel.nearestEdge(4, start: 4, end: 6))
    }

    func testBeforeGoesToStart() {
        XCTAssertEqual(EditorModel.nearestEdge(1, start: 4, end: 6), 4)
        XCTAssertEqual(EditorModel.nearestEdge(1, start: 4, end: 6, lead: 0.05) ?? 0, 4.05, accuracy: 1e-9)
    }

    func testAfterGoesToLastFrame() {
        let t = EditorModel.nearestEdge(10, start: 4, end: 6, lead: 0.05) ?? 0
        XCTAssertEqual(t, 6 - 1.0 / 30, accuracy: 1e-9)
        XCTAssertLessThan(t, 6)
        // right at the end counts as after it
        XCTAssertEqual(EditorModel.nearestEdge(6, start: 4, end: 6) ?? 0, 6 - 1.0 / 30, accuracy: 1e-9)
    }

    func testTinyBlockStaysInside() {
        let t = EditorModel.nearestEdge(10, start: 4, end: 4.02, lead: 0.05) ?? 0
        XCTAssertGreaterThanOrEqual(t, 4)
        XCTAssertLessThan(t, 4.02 + 1e-9)
    }
}
