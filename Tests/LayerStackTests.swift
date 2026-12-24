import CoreImage
import UIKit
import XCTest
@testable import Bombocut

/// A Stack of layers only (iOS 1.5 24, Krystof 2026-12-15: "Chci moct udělat Stack jen z overlays / texts"):
/// made from two layers or more, its time is their span, kept while it has a layer, drawn as one group.
@MainActor
final class LayerStackTests: XCTestCase {
    private let size = CGSize(width: 100, height: 100)
    private let ctx = CIContext()

    override func tearDown() {
        OverlayStore.shared.update([], canvasAspect: 1)
        super.tearDown()
    }

    func testMadeFromLayersOnly() {
        var p = Project(name: "layers")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 6)]
        p.overlays = [Overlay(kind: .adjustment, start: 1, duration: 2), Overlay(kind: .image(file: "x.png"), start: 2, duration: 3)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        // Krystof's repro: the adjustment layer and a GIF, no clip: Stack (2) was greyed out
        model.startStackPick()
        for o in p.overlays { model.togglePick(o.id) }
        XCTAssertTrue(model.pickIsEnough(model.pick!))
        model.finishPick(apply: true)

        XCTAssertEqual(model.project.stacks.count, 1)
        let st = model.project.stacks[0]
        XCTAssertTrue(st.isLayersOnly)
        XCTAssertEqual(Set(st.layerIDs), Set(p.overlays.map(\.id)))
        XCTAssertEqual(model.selectedStackID, st.id)
        let t = model.project.stackTime(st)
        XCTAssertEqual(t?.start ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(t?.end ?? 0, 5, accuracy: 1e-9)
        model.undo()
        XCTAssertEqual(model.project.stacks.count, 0)
    }

    func testOneLayerIsNotEnoughAndAnEmptyOneGoes() {
        var p = Project(name: "one")
        p.overlays = [Overlay(kind: .text("Hi"), start: 0, duration: 2), Overlay(kind: .text("Yo"), start: 0, duration: 2)]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.startStackPick()
        model.togglePick(p.overlays[0].id)
        XCTAssertFalse(model.pickIsEnough(model.pick!))
        model.finishPick(apply: false)

        var q = p
        var st = ClipStack(clipIDs: [])
        st.layerIDs = p.overlays.map(\.id)
        q.stacks = [st]
        q.cleanStacks()
        XCTAssertEqual(q.stacks.count, 1)          // kept: it has layers (no clips is fine)
        q.overlays.removeAll()
        q.cleanStacks()
        XCTAssertEqual(q.stacks.count, 0)          // its layers are gone: so is it
    }

    /// Saved and opened again; its layers can't be in a Stack of clips at the same time.
    func testSavedAndLayersInOneStackOnly() throws {
        var p = Project(name: "save")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 6)]
        p.overlays = [Overlay(kind: .text("Hi"), start: 0, duration: 2), Overlay(kind: .text("Yo"), start: 0, duration: 2)]
        var clipStack = ClipStack(clipIDs: [p.clips[0].id])
        clipStack.layerIDs = [p.overlays[0].id]
        p.stacks = [clipStack]
        var st = ClipStack(clipIDs: [])
        st.layerIDs = p.overlays.map(\.id)
        p.putStack(st)
        XCTAssertEqual(p.stacks.first { $0.id == clipStack.id }?.layerIDs ?? [], [])
        let back = try JSONDecoder().decode(ClipStack.self, from: JSONEncoder().encode(p.stacks.first { $0.id == st.id }!))
        XCTAssertTrue(back.isLayersOnly)
        XCTAssertEqual(back.layerIDs, st.layerIDs)
    }

    /// Drawn as one group: the Stack's placement (zoomed out to half) goes on both its layers together.
    func testDrawnAsOneGroup() throws {
        let file = try redPicture()
        var a = Overlay(kind: .image(file: file), start: 0, duration: 3)
        a.aspect = 1
        var b = Overlay(kind: .image(file: file), start: 0, duration: 3)
        b.aspect = 1
        b.transform.scale = 0.2
        var p = Project(name: "group")
        p.overlays = [a, b]
        var st = ClipStack(clipIDs: [])
        st.layerIDs = [a.id, b.id]
        p.stacks = [st]
        OverlayStore.shared.update(p)
        OverlayStore.shared.update(p.overlays, canvasAspect: 1)   // a square canvas, like the test frame
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(origin: .zero, size: size))
        // no layer of its own: the layers draw as they are
        let plain = OverlayRenderer.shared.draw(on: blue, at: 1, size: size) { _ in nil }
        let n0 = reds(plain)
        XCTAssertGreaterThan(n0, 100)

        // zoomed out to half as one group: about a quarter of the red, what is under shows around it
        p.stacks[0].transform.scale = 0.5
        OverlayStore.shared.update(p)
        OverlayStore.shared.update(p.overlays, canvasAspect: 1)
        let out = OverlayRenderer.shared.draw(on: blue, at: 1, size: size) { _ in nil }
        let n1 = reds(out)
        XCTAssertGreaterThan(n1, n0 / 8)
        XCTAssertLessThan(n1, n0 / 2)
        XCTAssertGreaterThan(Int(pixel(out, 50, 50)[0]), 200)   // the middle: the layers, red

        // its effects too (Low Quality on the layers), the rest stays see-through: the same blue around them
        p.stacks[0].fx = ClipFX.factory(.lowQuality)
        OverlayStore.shared.update(p)
        OverlayStore.shared.update(p.overlays, canvasAspect: 1)
        let looked = OverlayRenderer.shared.draw(on: blue, at: 1, size: size) { _ in nil }
        XCTAssertEqual(blues(looked), blues(out), accuracy: n0 / 10)
    }

    /// A Stack at half opacity keeps it with an effect on: an effect that does nothing here (a still Camera Shake)
    /// made it a quarter, and Gaussian Blur was cut off at the layers' old outline.
    func testEffectsKeepTheSeeThroughParts() throws {
        let file = try redPicture()
        var a = Overlay(kind: .image(file: file), start: 0, duration: 3)
        a.aspect = 1
        a.transform.scale = 0.5
        var b = a
        b.id = UUID()
        var p = Project(name: "half")
        p.overlays = [a, b]
        var st = ClipStack(clipIDs: [])
        st.layerIDs = [a.id, b.id]
        st.opacity = 0.5
        p.stacks = [st]
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(origin: .zero, size: size))
        func shown(_ fx: ClipFX?) -> CIImage {
            p.stacks[0].fx = fx
            OverlayStore.shared.update(p)
            OverlayStore.shared.update(p.overlays, canvasAspect: 1)
            return OverlayRenderer.shared.draw(on: blue, at: 1, size: size) { _ in nil }
        }
        let plain = pixel(shown(nil), 50, 50)
        XCTAssertGreaterThan(Int(plain[0]), 100)
        var shake = ClipFX.factory(.cameraShake)
        shake.shake?.intensity = 0
        let still = pixel(shown(shake), 50, 50)
        for (x, y) in zip(plain, still) { XCTAssertEqual(Int(x), Int(y), accuracy: 2, "\(still), without it \(plain)") }
        // the blur reaches past the layers' edge
        let sharp = shown(nil)
        let edge = try XCTUnwrap((1..<50).first { pixel(sharp, $0, 50)[0] > 50 })
        XCTAssertLessThan(pixel(sharp, edge - 1, 50)[0], 5)
        var blur = ClipFX.factory(.gaussianBlur)
        blur.gaussian?.amount = 0.5
        XCTAssertGreaterThan(pixel(shown(blur), edge - 1, 50)[0], 10)
    }

    private func pixels(_ img: CIImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 100 * 100 * 4)
        ctx.render(img, toBitmap: &px, rowBytes: 400, bounds: CGRect(origin: .zero, size: size), format: .RGBA8,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px
    }

    private func reds(_ img: CIImage) -> Int {
        let px = pixels(img)
        return stride(from: 0, to: px.count, by: 4).filter { px[$0] > 180 && px[$0 + 2] < 120 }.count
    }

    private func blues(_ img: CIImage) -> Int {
        let px = pixels(img)
        return stride(from: 0, to: px.count, by: 4).filter { px[$0 + 2] > 200 && px[$0] < 60 }.count
    }

    /// An adjustment layer in the group still changes everything under it (the video), not only the group.
    func testAdjustmentLayerInTheGroupStillWorksOnWhatIsUnder() throws {
        let file = try redPicture()
        var pic = Overlay(kind: .image(file: file), start: 0, duration: 3)
        pic.aspect = 1
        pic.transform.scale = 0.2
        var adj = Overlay(kind: .adjustment, start: 0, duration: 3)
        adj.effects.saturation = -1
        var p = Project(name: "group adj")
        p.overlays = [pic, adj]
        var st = ClipStack(clipIDs: [])
        st.layerIDs = [pic.id, adj.id]
        st.transform.rotation = 0.2
        p.stacks = [st]
        OverlayStore.shared.update(p)
        OverlayStore.shared.update(p.overlays, canvasAspect: 1)
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(origin: .zero, size: size))
        let out = OverlayRenderer.shared.draw(on: blue, at: 1, size: size) { _ in nil }
        let px = pixel(out, 3, 3)   // the corner: the blue under it, made grey
        XCTAssertLessThan(abs(Int(px[0]) - Int(px[2])), 12, "\(px)")
    }

    // MARK: Helpers

    private func pixel(_ img: CIImage, _ x: Int, _ y: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px
    }

    private func redPicture() throws -> String {
        let name = "layer-stack-test-red.png"
        try FileManager.default.createDirectory(at: Paths.media, withIntermediateDirectories: true)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { c in
            UIColor.red.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        try XCTUnwrap(img.pngData()).write(to: Paths.mediaURL(name))
        return name
    }
}
