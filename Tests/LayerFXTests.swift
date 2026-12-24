import CoreImage
import UIKit
import XCTest
@testable import Bombocut

/// Effects on texts, pictures and videos (iOS 1.4.1, Krystof 2026-12-10: "Efekty musí jít přidat i na overlays a
/// texts"): saved with the layer, only the ones that fit, one undo step, Apply to for layers, and drawn.
@MainActor
final class LayerFXTests: XCTestCase {
    private func stillClip() async throws -> Clip {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("layerfx-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 4)
    }

    func testLayerEffectIsSavedAndOldSavesHaveNone() throws {
        var o = Overlay(kind: .image(file: "x.png"), start: 1, duration: 2)
        var fx = ClipFX.factory(.vhs)
        fx.vhs?.noise = 0.8
        o.fx = fx
        let back = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.fx, fx)

        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Overlay(kind: .text("Hi"), start: 0, duration: 1))) as! [String: Any]
        old.removeValue(forKey: "fx")
        let read = try JSONDecoder().decode(Overlay.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(read.fx)
    }

    func testTextsSkipTheWholePictureLooks() {
        let text = Overlay(kind: .text("Hi"), start: 0, duration: 1)
        let pic = Overlay(kind: .image(file: "x.png"), start: 0, duration: 1)
        let adj = Overlay(kind: .adjustment, start: 0, duration: 1)
        for k in FXKind.allCases {
            XCTAssertTrue(k.fits(pic), "\(k)")
            // an adjustment layer: the whole picture ones (iOS 1.5 24, see AdjustmentStackFXTests), since iOS 1.5.2 28
            // also Censor and the time effects (see AdjustmentAreaTests)
            XCTAssertEqual(k.fits(adj), k.onAdjustment, "\(k)")
            // a text has no eyes: no Censor Bar there (iOS 1.5 11); Lens Blur and Helios are whole picture looks
            // (iOS 1.5 16)
            let whole: Set<FXKind> = [.vhs, .dadcam, .censorBar, .lensBlur, .helios]
            XCTAssertEqual(k.fits(text), !whole.contains(k), "\(k)")
        }
        var t = text
        t.fx = ClipFX.factory(.vhs)
        XCTAssertEqual(t.shownFXs, [])   // one that doesn't fit never plays
        t.fx = ClipFX.factory(.cameraShake)
        XCTAssertEqual(t.shownFXs.map(\.kind), [.cameraShake])
    }

    /// The before / after eye shows for an effect from the Effects library too (on a clip or a layer), and holding
    /// it turns those effects off in the preview only.
    func testEyeShowsForLibraryEffects() async throws {
        var p = Project(name: "Eye FX")
        p.clips = [try await stillClip()]
        p.overlays = [Overlay(kind: .image(file: "x.png"), start: 0, duration: 2)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        XCTAssertFalse(model.hasAnyEffects)
        model.selectedClipID = p.clips[0].id
        model.toggleFX(.contactShadow)
        XCTAssertTrue(model.hasAnyEffects)
        model.toggleFX(.contactShadow)   // a second tap takes it off
        XCTAssertFalse(model.hasAnyEffects)
        model.selectedOverlayID = p.overlays[0].id
        model.toggleFX(.vhs)
        XCTAssertTrue(model.hasAnyEffects)
        // held: the layer's effect is off in the preview, never in the export
        let o = model.project.overlays[0]
        model.setEffectsBypassed(true)
        XCTAssertEqual(OverlayRenderer.effects(o, preview: true), [])
        XCTAssertEqual(OverlayRenderer.effects(o, preview: false).map(\.kind), [.vhs])
        model.setEffectsBypassed(false)
        XCTAssertEqual(OverlayRenderer.effects(o, preview: true).map(\.kind), [.vhs])
        // a text with an effect it doesn't take (never plays): no eye for it
        var q = Project(name: "Eye text")
        q.clips = [try await stillClip()]
        var text = Overlay(kind: .text("Hi"), start: 0, duration: 2)
        text.fx = ClipFX.factory(.vhs)
        q.overlays = [text]
        let m2 = EditorModel(project: q, store: ProjectStore())
        defer { m2.tearDown() }
        XCTAssertFalse(m2.hasAnyEffects)
    }

    func testEffectsPanelWorksOnTheSelectedLayerWithUndo() async throws {
        var p = Project(name: "Layer FX")
        p.clips = [try await stillClip()]
        p.overlays = [Overlay(kind: .text("Hi"), start: 0, duration: 2)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = p.overlays[0].id

        XCTAssertEqual(model.fxTarget, .layer(0))
        XCTAssertFalse(model.fxFits(.vhs))
        model.toggleFX(.vhs)   // not on offer for a text: nothing happens
        XCTAssertNil(model.project.overlays[0].fx)

        model.toggleFX(.cameraShake)
        XCTAssertEqual(model.project.overlays[0].fx?.kind, .cameraShake)
        XCTAssertNil(model.project.clips[0].fx)   // the clip under it stays as it was
        model.changeFX { $0.shake?.seed = 7 }
        XCTAssertEqual(model.project.overlays[0].fx?.shake?.seed, 7)

        model.undo()
        XCTAssertNotEqual(model.project.overlays[0].fx?.shake?.seed, 7)
        model.undo()
        XCTAssertNil(model.project.overlays[0].fx)
    }

    func testApplyToAllLayersSkipsTextsThatDontTakeIt() async throws {
        var p = Project(name: "Layer FX all")
        p.clips = [try await stillClip()]
        p.overlays = [Overlay(kind: .image(file: "a.png"), start: 0, duration: 2),
                      Overlay(kind: .image(file: "b.png"), start: 0, duration: 2),
                      Overlay(kind: .text("Hi"), start: 0, duration: 2)]
        p.overlays[0].fx = ClipFX.factory(.vhs)
        let (a, b, text) = (p.overlays[0].id, p.overlays[1].id, p.overlays[2].id)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        // the editor keeps its own order of the layers (texts above pictures): look them up by id
        func fx(_ id: UUID) -> ClipFX? { model.project.overlays.first { $0.id == id }?.fx }
        model.selectedOverlayID = a

        model.applyToAll(.overlayFX)
        XCTAssertEqual(fx(b)?.kind, .vhs)
        XCTAssertNil(fx(text))
        XCTAssertNil(model.project.clips[0].fx)

        // a shake goes on the text too, and one undo takes it all back
        model.changeFX { $0 = ClipFX.factory(.cameraShake) }
        model.applyToAll(.overlayFX)
        XCTAssertEqual(fx(text)?.kind, .cameraShake)
        model.undo()
        XCTAssertNil(fx(text))
    }

    func testDropShadowAndShakeChangeTheDrawnText() {
        let size = CGSize(width: 640, height: 360)
        var o = Overlay(kind: .text("BOOM"), start: 0, duration: 3)
        let none: (UUID) -> (CIImage, CGAffineTransform)? = { _ in nil }
        let plain = OverlayRenderer.shared.layer(o, at: 1, size: size, canvasAspect: 16.0 / 9, video: none)
        XCTAssertNotNil(plain)

        o.fx = ClipFX.factory(.dropShadow)
        let shadowed = OverlayRenderer.shared.layer(o, at: 1, size: size, canvasAspect: 16.0 / 9, video: none)
        // the shadow falls down and to the right: the layer reaches further than the text alone
        XCTAssertGreaterThan(shadowed!.extent.maxX, plain!.extent.maxX)
        XCTAssertLessThan(shadowed!.extent.minY, plain!.extent.minY)

        o.fx = ClipFX.factory(.cameraShake)
        o.fx?.shake?.shutter = 0
        o.fx?.shake?.intensity = 1
        let a = OverlayRenderer.shared.layer(o, at: 0.3, size: size, canvasAspect: 16.0 / 9, video: none)!.extent
        let b = OverlayRenderer.shared.layer(o, at: 1.7, size: size, canvasAspect: 16.0 / 9, video: none)!.extent
        XCTAssertNotEqual(a, b)   // it moves
    }

    func testStopMotionHoldsTheLayersMoves() {
        var o = Overlay(kind: .text("Hi"), start: 2, duration: 4)
        o.fx = ClipFX.factory(.stopMotion)
        o.fx?.stopMotion?.fps = 4
        // a quarter second per held frame, from the layer's own start
        XCTAssertEqual(OverlayRenderer.held(o, at: 2.1, preview: false), 2.0, accuracy: 1e-9)
        XCTAssertEqual(OverlayRenderer.held(o, at: 2.3, preview: false), 2.25, accuracy: 1e-9)
        o.fx = nil
        XCTAssertEqual(OverlayRenderer.held(o, at: 2.3, preview: false), 2.3, accuracy: 1e-9)
    }

    /// A picture layer with a filter (or Adjust, a mask) keeps its finished look in memory. Censor put on it later
    /// has to show, not the look kept from before: the preview and the export went on showing the face (audit 1.5.2).
    func testCensorShowsOnAPictureWithAFilter() throws {
        let file = "test-censor-\(UUID().uuidString).png"
        let png = Paths.mediaURL(file)
        defer { try? FileManager.default.removeItem(at: png) }
        let side = CGSize(width: 200, height: 200)
        // black and white stripes: any censor turns them gray
        let img = UIGraphicsImageRenderer(size: side).image { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: side))
            UIColor.black.setFill()
            for k in 0..<20 { c.fill(CGRect(x: k * 10, y: 0, width: 5, height: 200)) }
        }
        try img.pngData()!.write(to: png)

        var o = Overlay(kind: .image(file: file), start: 0, duration: 2)
        o.effects.contrast = 0.3
        let context = CIContext(options: [.workingColorSpace: FrameCompositor.videoSpace])
        func contrast(_ o: Overlay) throws -> Int {
            let out = try XCTUnwrap(OverlayRenderer.shared.layer(o, at: 1, size: CGSize(width: 200, height: 200), canvasAspect: 1,
                                                                  preview: false) { _ in nil })
            var px = [UInt8](repeating: 0, count: 40 * 4)
            context.render(out, toBitmap: &px, rowBytes: 160, bounds: CGRect(x: 80, y: 100, width: 40, height: 1), format: .RGBA8,
                           colorSpace: FrameCompositor.videoSpace)
            let v = stride(from: 0, to: px.count, by: 4).map { Int(px[$0]) }
            return v.max()! - v.min()!
        }
        XCTAssertGreaterThan(try contrast(o), 150, "the stripes")
        var fx = ClipFX.factory(.censor)
        fx.censor?.style = CensorStyle.blur
        fx.censor?.blockSize = 1
        o.fxs = [fx]
        XCTAssertLessThan(try contrast(o), 60, "the stripes under the censor")
    }
}
