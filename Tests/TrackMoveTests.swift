import CoreImage
import XCTest
@testable import Bombocut

/// Video is video wherever it lies: a clip moved up into a layer and back down into the main track comes back
/// the same (part of the file, speed, placement, look), in the same place.
@MainActor
final class TrackMoveTests: XCTestCase {
    private func clip(_ name: String) -> Clip {
        var c = Clip(mediaFile: name, sourceDuration: 10)
        c.aspect = 16.0 / 9
        return c
    }

    func testClipUpAndBackDown() {
        var p = Project(name: "Tracks")
        var mid = clip("b.mov")
        mid.inPoint = 2
        mid.outPoint = 6
        mid.speed = 2
        mid.transform = ClipTransform(x: 0.1, y: -0.05, scale: 1.3, rotation: 0.2)
        mid.opacity = 0.8
        mid.effects.exposure = 0.4
        mid.volume = 0.5
        mid.fx = ClipFX.factory(.mosaic)
        p.clips = [clip("a.mov"), mid, clip("c.mov")]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }

        model.selectedClipID = mid.id
        model.moveClipToLayer()
        XCTAssertEqual(model.project.clips.count, 2)
        XCTAssertEqual(model.project.overlays.count, 1)
        let o = model.project.overlays[0]
        XCTAssertTrue(o.kind.isVideo)
        XCTAssertEqual(o.duration, 2, accuracy: 0.01)

        model.selectOverlay(o.id)
        XCTAssertTrue(model.canMoveToMainTrack)
        model.moveOverlayToMainTrack()
        XCTAssertEqual(model.project.overlays.count, 0)
        XCTAssertEqual(model.project.clips.count, 3)
        let back = model.project.clips[1]
        XCTAssertEqual(back.mediaFile, "b.mov")
        XCTAssertEqual(back.inPoint, 2, accuracy: 0.01)
        XCTAssertEqual(back.outPoint, 6, accuracy: 0.01)
        XCTAssertEqual(back.speed, 2, accuracy: 0.01)
        XCTAssertEqual(back.duration, 2, accuracy: 0.02)
        XCTAssertEqual(back.transform.x, 0.1, accuracy: 0.001)
        XCTAssertEqual(back.transform.y, -0.05, accuracy: 0.001)
        XCTAssertEqual(back.transform.scale, 1.3, accuracy: 0.001)
        XCTAssertEqual(back.transform.rotation, 0.2, accuracy: 0.001)
        XCTAssertEqual(back.opacity, 0.8, accuracy: 0.001)
        XCTAssertEqual(back.effects.exposure, 0.4, accuracy: 0.001)
        XCTAssertEqual(back.volume, 0.5, accuracy: 0.001)
        XCTAssertEqual(back.fx?.kind, .mosaic)
        XCTAssertEqual(model.selectedClipID, back.id)
    }

    func testFitAndFillLayer() {
        var p = Project(name: "Fill")
        p.clips = [clip("a.mov")]
        var o = Overlay(kind: .video(file: "b.mov", sourceDuration: 10, inPoint: 0), start: 0, duration: 2)
        o.aspect = 16.0 / 9
        o.transform = ClipTransform(x: 0.3, y: 0.2, scale: 0.5, rotation: 1)
        p.overlays = [o]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectOverlay(o.id)
        let A = model.project.canvas.aspect
        let base = o.baseFraction(canvasAspect: A)

        model.fitOverlay(fill: true)
        var t = model.project.overlays[0].transform
        XCTAssertEqual(t.x, 0, accuracy: 1e-6)
        XCTAssertEqual(t.rotation, 0, accuracy: 1e-6)
        let fill = Clip.baseFraction(aspect: 16.0 / 9, fill: true, canvasAspect: A)
        XCTAssertEqual(t.scale, fill.width / base.width, accuracy: 1e-6)
        // covers the whole canvas
        XCTAssertGreaterThanOrEqual(base.width * t.scale, 0.999)
        XCTAssertGreaterThanOrEqual(base.height * t.scale, 0.999)

        model.fitOverlay(fill: false)
        t = model.project.overlays[0].transform
        // fits inside, touching two edges
        XCTAssertEqual(max(base.width * t.scale, base.height * t.scale), 1, accuracy: 0.001)

        model.resetOverlayTransform()
        XCTAssertTrue(model.project.overlays[0].transform.isIdentity)
    }

    /// A layer's effect is saved with the project and changes its picture like a clip's.
    func testLayerEffect() throws {
        var o = Overlay(kind: .video(file: "b.mov", sourceDuration: 10, inPoint: 0), start: 0, duration: 2)
        o.aspect = 1
        o.fx = ClipFX.factory(.cameraShake)
        let saved = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(saved.fx?.kind, .cameraShake)
        XCTAssertNil(try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(Overlay(kind: .text("a"), start: 0, duration: 1))).fx)

        // a picture with detail: a checkerboard
        let frame = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
            .applyingFilter("CICheckerboardGenerator", parameters: ["inputWidth": 5, "inputColor0": CIColor.white,
                                                                   "inputColor1": CIColor.black])
            .cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
        let size = CGSize(width: 400, height: 400)
        func render(_ o: Overlay, at t: Double) -> [UInt8] {
            let img = OverlayRenderer.shared.layer(o, at: t, size: size, canvasAspect: 1) { _ in (frame, .identity) }!
            let ctx = CIContext()
            var px = [UInt8](repeating: 0, count: 400 * 400 * 4)
            ctx.render(img.composited(over: CIImage(color: .gray).cropped(to: CGRect(origin: .zero, size: size))),
                       toBitmap: &px, rowBytes: 400 * 4, bounds: CGRect(origin: .zero, size: size), format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return px
        }
        var plain = o
        plain.fx = nil
        let still = render(plain, at: 0.5)
        XCTAssertEqual(still, render(plain, at: 0.9), "no effect: the same picture at two moments")
        XCTAssertNotEqual(render(o, at: 0.5), render(o, at: 0.9), "Camera Shake moves it")
        var mosaic = plain
        mosaic.fx = ClipFX.factory(.mosaic)
        mosaic.fx?.mosaic?.blockSize = 1
        XCTAssertNotEqual(render(mosaic, at: 0.5), still, "Mosaic changes it")
    }
}
