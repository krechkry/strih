import Metal
import UIKit
import XCTest
@testable import Bombocut

/// Apply to makes an independent copy (inbox 2026-12-17, Krystof: Adjust copied from one GIF to another, then a
/// change on one changed the other too, "jako link"). After a copy each item keeps its own settings.
@MainActor
final class CopyIndependentTests: XCTestCase {
    private func gif(_ file: String) -> Overlay {
        var o = Overlay(kind: .video(file: file, sourceDuration: 60, inPoint: 0), start: 0, duration: 3)
        o.loop = 1
        o.aspect = 1
        return o
    }

    private func sticker() -> Overlay {
        var o = Overlay(kind: .sticker("bombo", color: .lime), start: 0, duration: 3)
        o.aspect = 1
        return o
    }

    private func probe(_ a: Overlay, _ b: Overlay, file: StaticString = #filePath, line: UInt = #line) {
        var p = Project(name: "copy is a copy")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 4)]
        var src = a
        src.effects.exposure = 0.4
        src.keys = [OverlayKey(t: 0, transform: ClipTransform(), opacity: 1),
                    OverlayKey(t: 2, transform: ClipTransform(x: 0.3, y: 0, scale: 1, rotation: 0), opacity: 1)]
        src.fxs = [ClipFX.factory(.vhs)]
        p.overlays = [src, b]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectOverlay(src.id)
        model.scrub(to: 1)

        for kind: EditorModel.ApplyKind in [.overlayAdjust, .overlayFX, .overlayTransform, .overlayStyle, .overlayFilter] {
            model.selectOverlay(src.id)
            model.startPick(kind)
            model.togglePick(b.id)
            model.finishPick(apply: true)
        }
        func o(_ id: UUID) -> Overlay { model.project.overlays.first { $0.id == id }! }
        // what shows at the playhead (on the Mac line a layer's keyframes carry its Adjust too, block 33)
        func look(_ id: UUID) -> Effects { o(id).effects(at: 1) }
        XCTAssertEqual(look(b.id).exposure, 0.4, accuracy: 1e-9, file: file, line: line)
        XCTAssertNotEqual(o(src.id).id, o(b.id).id, file: file, line: line)
        // the keyframes came along as the copy's own
        XCTAssertEqual(o(b.id).keys.count, 2, file: file, line: line)
        XCTAssertTrue(Set(o(b.id).keys.map(\.id)).isDisjoint(with: o(src.id).keys.map(\.id)), file: file, line: line)

        // the source changes: the copy stays
        model.selectOverlay(src.id)
        model.lookEditBegan()
        model.editLook { $0.effects.exposure = -0.7 }
        model.lookEditEnded()
        XCTAssertEqual(look(src.id).exposure, -0.7, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(look(b.id).exposure, 0.4, accuracy: 1e-9, file: file, line: line)

        // and the copy changes: the source stays
        model.selectOverlay(b.id)
        XCTAssertEqual(model.selectedOverlayID, b.id, file: file, line: line)
        model.lookEditBegan()
        model.editLook { $0.effects.saturation = 0.5; $0.opacity = 0.3 }
        model.lookEditEnded()
        XCTAssertEqual(look(b.id).saturation, 0.5, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(look(src.id).saturation, 0, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(o(src.id).opacity, 1, accuracy: 1e-9, file: file, line: line)
    }

    func testGifToGif() { probe(gif("g1.mov"), gif("g2.mov")) }
    func testSameGifTwice() { probe(gif("g.mov"), gif("g.mov")) }
    func testStickerToSticker() { probe(sticker(), sticker()) }
    func testGifToSticker() { probe(gif("g.mov"), sticker()) }

    // MARK: Drawing

    /// The brightness of the drawn frame at (x, y) in 0...1 (y down), on a 200 x 100 canvas.
    private func brightness(_ img: CIImage, _ x: Int, _ y: Int) -> Double {
        var px = [UInt8](repeating: 0, count: 4)
        CIContext().render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: 100 - y, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Double(px[0]) + Double(px[1]) + Double(px[2])) / (3 * 255)
    }

    /// Two GIFs side by side after a copy, then only one of them darkened: on screen too, only that one is darker.
    func testDrawnSeparately() {
        let size = CGSize(width: 200, height: 100)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        var a = gif("g.mov"), b = gif("g.mov")
        a.transform = ClipTransform(x: -0.25, y: 0, scale: 0.4, rotation: 0)
        b.transform = ClipTransform(x: 0.25, y: 0, scale: 0.4, rotation: 0)
        a.effects.exposure = 0.3
        b.effects = a.effects         // the copy
        a.effects.exposure = -0.8     // then one changes
        OverlayStore.shared.update([a, b], canvasAspect: 2)
        defer { OverlayStore.shared.update([], canvasAspect: 1) }
        let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        let out = OverlayRenderer.shared.draw(on: black, at: 1, size: size) { _ in (grey, .identity) }
        let left = brightness(out, 50, 50), right = brightness(out, 150, 50)
        XCTAssertGreaterThan(right, 0.3)
        XCTAssertLessThan(left, right - 0.15, "the darkened GIF and the other one must look different")
    }

    /// Krystof's steps (2026-12-18): two Bombo dance GIFs, Adjust > Curves, Apply to > Pick the other one, then the
    /// curve changed on one of them.
    func testBomboDanceCurves() {
        func dance(_ file: String, at x: Double) -> Overlay {
            var o = gif(file)
            o.loop = BomboDance.squat.loop
            o.speed = 1
            o.volume = 0
            o.transform.x = x
            return o
        }
        var p = Project(name: "dances")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 4)]
        var a = dance("gif-a.mov", at: -0.2), b = dance("gif-b.mov", at: 0.2)
        a.effects.curve = [0, 0, 0.5, 0.8, 1, 1]
        p.overlays = [a, b]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        func o(_ id: UUID) -> Overlay { model.project.overlays.first { $0.id == id }! }
        model.selectOverlay(a.id)
        model.scrub(to: 1)
        model.startPick(.overlayAdjust)
        model.togglePick(b.id)
        model.finishPick(apply: true)
        XCTAssertEqual(o(b.id).effects.curve, [0, 0, 0.5, 0.8, 1, 1])

        // the copy's curve changes: the source keeps its own
        model.selectOverlay(b.id)
        model.lookEditBegan()
        model.editLook { $0.effects.curve = [0, 0, 0.5, 0.2, 1, 1] }
        model.lookEditEnded()
        XCTAssertEqual(o(b.id).effects.curve, [0, 0, 0.5, 0.2, 1, 1])
        XCTAssertEqual(o(a.id).effects.curve, [0, 0, 0.5, 0.8, 1, 1])
        // and the other way
        model.selectOverlay(a.id)
        model.lookEditBegan()
        model.editLook { $0.effects.curveR = [0, 0, 0.5, 0.9, 1, 1] }
        model.lookEditEnded()
        XCTAssertEqual(o(b.id).effects.curveR, Effects.flatCurve)
        // the same with All
        model.applyToAll(.overlayAdjust)
        model.selectOverlay(b.id)
        model.lookEditBegan()
        model.editLook { $0.effects.curveG = [0, 0, 0.5, 0.1, 1, 1] }
        model.lookEditEnded()
        XCTAssertEqual(o(a.id).effects.curveG, Effects.flatCurve)
        XCTAssertEqual(o(a.id).effects.curveR, [0, 0, 0.5, 0.9, 1, 1])
    }

    /// Two GIFs in one frame, each with its own curve: each is drawn with its own (Core Image must not reuse one
    /// curve table for both).
    func testCurvesDrawnSeparately() {
        let size = CGSize(width: 200, height: 100)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        var a = gif("g.mov"), b = gif("g.mov")
        a.transform = ClipTransform(x: -0.25, y: 0, scale: 0.4, rotation: 0)
        b.transform = ClipTransform(x: 0.25, y: 0, scale: 0.4, rotation: 0)
        a.effects.curve = [0, 0, 0.5, 0.1, 1, 1]    // darker
        b.effects.curve = [0, 0, 0.5, 0.9, 1, 1]    // brighter
        OverlayStore.shared.update([a, b], canvasAspect: 2)
        defer { OverlayStore.shared.update([], canvasAspect: 1) }
        let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        // one context for every frame, like the player's (FrameCompositor)
        let ctx = CIContext(mtlDevice: MTLCreateSystemDefaultDevice()!,
                            options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.itur_709)!, .cacheIntermediates: false])
        func shade(_ img: CIImage, _ x: Int) -> Double {
            var px = [UInt8](repeating: 0, count: 4)
            ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: 50, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (Double(px[0]) + Double(px[1]) + Double(px[2])) / (3 * 255)
        }
        for step in 0..<3 {
            if step == 2 {
                // the copy changes: only it
                b.effects.curve = [0, 0, 0.5, 0.05, 1, 1]
                OverlayStore.shared.update([a, b], canvasAspect: 2)
            }
            let out = OverlayRenderer.shared.draw(on: black, at: 1, size: size) { _ in (grey, .identity) }
            let left = shade(out, 50), right = shade(out, 150)
            XCTAssertLessThan(left, 0.3, "left keeps its dark curve (\(step))")
            if step < 2 { XCTAssertGreaterThan(right, 0.7, "right keeps its bright curve (\(step))") }
            else { XCTAssertLessThan(right, 0.3, "right takes its new curve") }
            if step == 2 { XCTAssertNotEqual(left, 0, accuracy: 0.001) }
        }
    }
}
