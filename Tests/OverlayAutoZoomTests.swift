import XCTest
@testable import Bombocut

/// AutoZoom and Fill on layers (iOS 1.5 26, Krystof 2026-12-16: layers behave like main clips).
@MainActor
final class OverlayAutoZoomTests: XCTestCase {
    private func layer(_ m: EditorModel, _ id: UUID) -> Overlay { m.project.overlays.first { $0.id == id }! }

    private func project() -> (Project, Overlay, Overlay, Overlay) {
        var p = Project(name: "layer zoom")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 6)]
        var pic = Overlay(kind: .image(file: "pic.png"), start: 1, duration: 4)
        pic.aspect = 1
        let text = Overlay(kind: .text("Hi"), start: 0, duration: 4)
        let adj = Overlay(kind: .adjustment, start: 0, duration: 4)
        p.overlays = [pic, text, adj]
        return (p, pic, text, adj)
    }

    /// The panel works on a picture or text layer, one undo step per change, not on an adjustment layer.
    func testAutoZoomOnALayer() {
        let (p, pic, text, adj) = project()
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }

        model.selectedOverlayID = pic.id
        XCTAssertTrue(model.editsAutoZoom)
        XCTAssertNil(model.editedAutoZoom)
        model.setAutoZoom(AutoZoom())
        XCTAssertNotNil(layer(model, pic.id).autoZoom)
        XCTAssertEqual(model.editedAutoZoom?.end.zoom ?? 0, 1.2, accuracy: 1e-9)
        // the start framing: the playhead goes to the layer's first frame
        model.selectAutoZoomFraming(end: false)
        XCTAssertEqual(model.currentTime, pic.start, accuracy: 0.01)
        XCTAssertEqual(model.autoZoomSpan?.0 ?? -1, pic.start, accuracy: 1e-9)
        model.liveEditBegan()
        model.editAutoZoomFraming { $0.zoom = 2 }
        model.liveEditEnded()
        XCTAssertEqual(layer(model, pic.id).autoZoom?.start.zoom ?? 0, 2, accuracy: 1e-9)
        model.undo()
        XCTAssertEqual(layer(model, pic.id).autoZoom?.start.zoom ?? 0, 1, accuracy: 1e-9)
        model.undo()
        XCTAssertNil(layer(model, pic.id).autoZoom)

        model.selectedOverlayID = text.id
        XCTAssertTrue(model.editsAutoZoom)
        model.setAutoZoom(AutoZoom())
        XCTAssertNotNil(layer(model, text.id).autoZoom)

        model.selectedOverlayID = adj.id
        XCTAssertFalse(model.editsAutoZoom)
        model.setAutoZoom(AutoZoom())
        XCTAssertNil(layer(model, adj.id).autoZoom)
    }

    /// Apply to all: a layer's AutoZoom goes to the other layers that take it, never to an adjustment layer.
    func testAutoZoomApplyToAllFromALayer() {
        let (p, pic, text, adj) = project()
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = pic.id
        var z = AutoZoom()
        z.end.zoom = 1.7
        model.setAutoZoom(z)
        model.applyToAll(.autoZoom)
        XCTAssertEqual(layer(model, text.id).autoZoom, z)
        XCTAssertNil(layer(model, adj.id).autoZoom)
    }

    /// Fill: the layer covers the whole frame, centered and upright, one undo step.
    func testFillALayer() {
        var (p, pic, _, _) = project()
        p.overlays[p.overlays.firstIndex { $0.id == pic.id }!].transform = ClipTransform(x: 0.2, y: -0.1, scale: 0.5, rotation: 0.3)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = pic.id
        model.fillOverlay()
        let t = layer(model, pic.id).transform
        XCTAssertEqual(t.x, 0, accuracy: 1e-9)
        XCTAssertEqual(t.rotation, 0, accuracy: 1e-9)
        let base = layer(model, pic.id).baseFraction(canvasAspect: model.project.canvas.aspect)
        XCTAssertGreaterThanOrEqual(Double(base.width) * t.scale, 0.999)
        XCTAssertGreaterThanOrEqual(Double(base.height) * t.scale, 0.999)
        model.undo()
        XCTAssertEqual(layer(model, pic.id).transform.scale, 0.5, accuracy: 1e-9)
    }
}
