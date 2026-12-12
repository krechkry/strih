import XCTest
@testable import Bombocut

/// Mac, block 28 (Krystof 2026-12-02, "celá timeline je volný canvas"): a clip dragged up out of V1 lands in the
/// layer row under the mouse, a video layer dragged down goes into V1 at the nearest cut.
@MainActor
final class FreeCanvasTests: XCTestCase {
    private func clip(_ name: String, _ len: Double = 4) -> Clip {
        var c = Clip(mediaFile: name, sourceDuration: 10)
        c.aspect = 16.0 / 9
        c.outPoint = len
        return c
    }

    private func text(_ start: Double, track: Int) -> Overlay {
        var o = Overlay(kind: .text("Hi"), start: start, duration: 2)
        o.track = track
        return o
    }

    func testNearestCut() {
        var p = Project(name: "Cuts")
        p.clips = [clip("a.mov"), clip("b.mov"), clip("c.mov")]   // cuts at 0, 4, 8, 12
        XCTAssertEqual(p.mainCut(near: 0.5), 0)
        XCTAssertEqual(p.mainCut(near: 5), 1)
        XCTAssertEqual(p.mainCut(near: 7), 2)
        XCTAssertEqual(p.mainCut(near: 30), 3)
    }

    func testLiftedClipGoesIntoTheRowUnderTheMouse() {
        var p = Project(name: "Lift")
        let mid = clip("b.mov")
        p.clips = [clip("a.mov"), mid, clip("c.mov")]
        // two text rows over the middle clip
        p.overlays = [text(4.5, track: 0), text(4.5, track: 1)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        XCTAssertTrue(model.liftBegin(mid.id, copy: false))
        XCTAssertEqual(model.liftRows, 2)
        // the top row is busy where the clip is: it gets a new row next to it, above the lower text
        model.liftRow(0)
        model.liftEnd(keep: true)
        let rows = model.project.overlayRows()
        XCTAssertEqual(model.project.clips.count, 2)
        XCTAssertEqual(rows.count, 3)
        let video = model.project.overlays.first { $0.kind.isVideo }!
        let videoRow = rows.firstIndex { $0.contains { $0.id == video.id } }!
        XCTAssertLessThan(videoRow, 2, "above the lower text row")
        // one undo puts the clip back
        model.undo()
        XCTAssertEqual(model.project.clips.count, 3)
        XCTAssertEqual(model.project.overlays.count, 2)
    }

    func testRowFromHowFarUp() {
        // just out of the clips: where it fits; then the lowest row, the next one up, and a new row on top
        let s = LaneLayout.strip / 2 + LaneLayout.gap
        XCTAssertNil(TimelineView.liftRow(up: s - 1, rows: 2))
        XCTAssertEqual(TimelineView.liftRow(up: s + 1, rows: 2), 1)
        XCTAssertEqual(TimelineView.liftRow(up: s + OverlayLane.rowStep + 1, rows: 2), 0)
        XCTAssertEqual(TimelineView.liftRow(up: s + OverlayLane.rowStep * 5, rows: 2), -1)
        XCTAssertNil(TimelineView.liftRow(up: 500, rows: 0))
    }

    func testPulledDownPastTheLowestRowIsV1() {
        // from the lowest of two rows: half a row down stays in the layers, past the clips' top quarter is V1
        XCTAssertFalse(OverlayLane.intoMain(OverlayLane.rowHeight / 2, from: 1, rows: 2))
        XCTAssertTrue(OverlayLane.intoMain(OverlayLane.rowStep + LaneLayout.strip * 0.5, from: 1, rows: 2))
        // from the top row it needs one more row
        XCTAssertFalse(OverlayLane.intoMain(OverlayLane.rowStep + LaneLayout.strip * 0.5 - OverlayLane.rowStep, from: 0, rows: 2))
    }

    func testVideoLayerCanGoDownTextCannot() {
        var p = Project(name: "Down")
        p.clips = [clip("a.mov"), clip("b.mov")]
        let v = Overlay(kind: .video(file: "c.mov", sourceDuration: 10, inPoint: 0), start: 3.6, duration: 2)
        let t = text(1, track: 1)
        p.overlays = [v, t]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        XCTAssertTrue(model.canGoToMainTrack(v.id))
        XCTAssertFalse(model.canGoToMainTrack(t.id))
        model.selectOverlay(v.id)
        model.moveOverlayToMainTrack()
        // nearest cut to 3.6 is 4 (between the two clips)
        XCTAssertEqual(model.project.clips.map(\.mediaFile), ["a.mov", "c.mov", "b.mov"])
    }
}
