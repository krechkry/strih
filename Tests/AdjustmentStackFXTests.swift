import CoreImage
import UIKit
import XCTest
@testable import Bombocut

/// Effects on adjustment layers and on Stacks (iOS 1.5 24): which ones each takes, saved with old projects
/// unchanged, the Effects panel on them with undo and Apply to, and drawn on the whole picture.
@MainActor
final class AdjustmentStackFXTests: XCTestCase {
    private let size = CGSize(width: 100, height: 100)
    private let ctx = CIContext()

    /// Effects start with the settings used last (app-wide): factory ones here, so a run doesn't depend on the last.
    override func setUp() {
        super.setUp()
        for k in FXKind.allCases { UserDefaults.standard.removeObject(forKey: "fxLast." + k.rawValue) }
    }

    override func tearDown() {
        OverlayStore.shared.update([], canvasAspect: 1)
        for k in FXKind.allCases { UserDefaults.standard.removeObject(forKey: "fxLast." + k.rawValue) }
        super.tearDown()
    }

    // MARK: Which effects

    func testAdjustmentLayersAndStacksTakeTheWholePictureEffects() {
        let adj = Overlay(kind: .adjustment, start: 0, duration: 1)
        let whole: Set<FXKind> = [.cameraShake, .vhs, .dadcam, .lowQuality, .lensBlur, .helios, .gaussianBlur, .invertColor, .wiggle, .paper, .lensDistortion, .fisheye]
        // iOS 1.5.2 28: an adjustment layer also takes Censor and the time effects (on the finished frame under it)
        let adjustment = whole.union([.censor, .censorBar, .stopMotion, .slowShutter])
        for k in FXKind.allCases {
            XCTAssertEqual(k.fits(adj), adjustment.contains(k), "\(k)")
            XCTAssertEqual(k.fitsStack, whole.contains(k) || k == .dropShadow || k == .contactShadow, "\(k)")
        }
        // the ones that need a clip's own footage never go on a Stack
        for k in [FXKind.censor, .censorBar, .stopMotion, .slowShutter] { XCTAssertFalse(k.fitsStack, "\(k)") }
    }

    // MARK: Saving

    func testStackEffectsAreSavedAndOldStacksOpenUnchanged() throws {
        var st = ClipStack(clipIDs: [UUID()])
        XCTAssertFalse(st.hasLayer)
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(st)) as! [String: Any]
        XCTAssertNil(plain["fx"])          // a Stack without effects is saved as before
        XCTAssertNil(plain["moreFX"])

        var vhs = ClipFX.factory(.vhs)
        vhs.vhs?.noise = 0.9
        st.fxs = [vhs, ClipFX.factory(.dropShadow)]
        XCTAssertTrue(st.hasLayer)         // its layer is drawn now
        let back = try JSONDecoder().decode(ClipStack.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(back.fxs, st.fxs)
        XCTAssertEqual(back.fx?.vhs?.noise, 0.9)

        // an old save (no fx keys) opens with no effects
        let old = try JSONDecoder().decode(ClipStack.self, from: JSONSerialization.data(withJSONObject: plain))
        XCTAssertEqual(old.fxs, [])
        XCTAssertEqual(old, ClipStack(clipIDs: st.clipIDs).with(id: old.id))
    }

    func testAStackEffectThatDoesntFitNeverPlays() {
        var st = ClipStack(clipIDs: [UUID()])
        st.fx = ClipFX.factory(.stopMotion)   // e.g. from a newer app or a broken save
        XCTAssertEqual(st.shownFXs, [])
        XCTAssertFalse(st.hasLayer)
    }

    func testAdjustmentLayerEffectsAreSaved() throws {
        var o = Overlay(kind: .adjustment, start: 1, duration: 2)
        o.fxs = [ClipFX.factory(.lowQuality), ClipFX.factory(.vhs)]
        let back = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.fxs.map(\.kind), [.lowQuality, .vhs])
        XCTAssertEqual(back.shownFXs.map(\.kind), [.lowQuality, .vhs])
    }

    // MARK: Effects panel

    func testEffectsPanelOnAStackWithUndo() async throws {
        var p = Project(name: "Stack FX")
        p.clips = [try await stillClip(), try await stillClip()]
        p.stacks = [ClipStack(clipIDs: p.clips.map(\.id))]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedStackID = p.stacks[0].id

        XCTAssertEqual(model.fxTarget, .stack(0))
        XCTAssertTrue(model.fxOnStack)
        XCTAssertFalse(model.fxFits(.censor))
        model.toggleFX(.stopMotion)        // not on offer for a Stack: nothing happens
        XCTAssertEqual(model.project.stacks[0].fxs, [])

        model.toggleFX(.vhs)
        model.toggleFX(.dropShadow)
        XCTAssertEqual(model.project.stacks[0].fxs.map(\.kind), [.vhs, .dropShadow])
        XCTAssertTrue(model.project.clips.allSatisfy { $0.fxs.isEmpty })   // the clips inside stay as they were
        XCTAssertTrue(model.hasAnyEffects)
        model.focusFX(.vhs)
        model.changeFX { $0.vhs?.text = .rec }
        XCTAssertEqual(model.project.stacks[0].fx?.vhs?.text, .rec)

        model.undo()
        XCTAssertNotEqual(model.project.stacks[0].fx?.vhs?.text, .rec)
        model.undo()
        XCTAssertEqual(model.project.stacks[0].fxs.map(\.kind), [.vhs])
        model.toggleFX(.vhs)               // a second tap takes it off
        XCTAssertEqual(model.project.stacks[0].fxs, [])
    }

    func testEffectsPanelOnAnAdjustmentLayerAndApplyTo() async throws {
        var p = Project(name: "Adjustment FX")
        p.clips = [try await stillClip()]
        p.overlays = [Overlay(kind: .adjustment, start: 0, duration: 2),
                      Overlay(kind: .adjustment, start: 2, duration: 2),
                      Overlay(kind: .image(file: "x.png"), start: 0, duration: 2)]
        let (a, b, pic) = (p.overlays[0].id, p.overlays[1].id, p.overlays[2].id)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        func fxs(_ id: UUID) -> [FXKind] { model.project.overlays.first { $0.id == id }?.fxs.map(\.kind) ?? [] }
        model.selectedOverlayID = a

        XCTAssertTrue(model.fxOnAdjustment)
        XCTAssertFalse(model.fxFits(.dropShadow))
        model.toggleFX(.dropShadow)        // no edge to cast it: nothing happens
        XCTAssertEqual(fxs(a), [])
        model.toggleFX(.cameraShake)
        model.toggleFX(.vhs)
        XCTAssertEqual(fxs(a), [.cameraShake, .vhs])
        XCTAssertNil(model.project.clips[0].fx)

        // Apply to: the other adjustment layer takes them, the picture layer doesn't
        model.applyToAll(.overlayFX)
        XCTAssertEqual(fxs(b), [.cameraShake, .vhs])
        XCTAssertEqual(fxs(pic), [])
        model.undo()
        XCTAssertEqual(fxs(b), [])
    }

    // MARK: Drawing

    /// An adjustment layer with Low Quality changes the frame under it while it runs, not before or after.
    func testAdjustmentLayerEffectChangesWhatIsUnder() {
        let under = stripes()
        var adj = Overlay(kind: .adjustment, start: 1, duration: 2)
        adj.fx = ClipFX.factory(.lowQuality)
        adj.fx?.lowQuality?.pixelation = 1
        let plain = OverlayRenderer.shared.adjusted(under, adj, at: 2, size: size)
        XCTAssertEqual(plain.extent, CGRect(origin: .zero, size: size))
        XCTAssertNotEqual(row(plain), row(under))

        // no effects and no Adjust: the frame stays as it is
        adj.fx = nil
        XCTAssertEqual(row(OverlayRenderer.shared.adjusted(under, adj, at: 2, size: size)), row(under))

        // drawn through the layers: only while it runs
        adj.fx = ClipFX.factory(.lowQuality)
        adj.fx?.lowQuality?.pixelation = 1
        OverlayStore.shared.update([adj], canvasAspect: 1)
        XCTAssertNotEqual(row(OverlayRenderer.shared.draw(on: under, at: 2, size: size) { _ in nil }), row(under))
        XCTAssertEqual(row(OverlayRenderer.shared.draw(on: under, at: 3.5, size: size) { _ in nil }), row(under))
    }

    /// Camera Shake on an adjustment layer moves the whole frame (it differs from moment to moment), and with
    /// Hide edges the frame's edges never show the background.
    func testAdjustmentLayerShakeMovesTheWholeFrame() {
        let under = stripes()
        var sh = ClipFX.factory(.cameraShake)
        sh.shake?.intensity = 1
        sh.shake?.shutter = 0
        sh.shake?.autoZoom = true
        let a = FXRenderer.wholeFrame(under, [sh], at: 0.3, size: size, preview: false)
        let b = FXRenderer.wholeFrame(under, [sh], at: 1.7, size: size, preview: false)
        XCTAssertEqual(a.extent, CGRect(origin: .zero, size: size))
        XCTAssertNotEqual(row(a), row(b))
        // the corners stay picture (white or red stripes), never the black background
        for img in [a, b] {
            for (x, y) in [(0, 0), (99, 0), (0, 99), (99, 99)] {
                XCTAssertGreaterThan(Int(pixel(img, x, y)[0]), 120, "corner \(x), \(y)")
            }
        }
        // with motion blur it still comes out (averaged), the same size
        sh.shake?.shutter = 180
        XCTAssertEqual(FXRenderer.wholeFrame(under, [sh], at: 0.3, size: size, preview: true).extent, a.extent)
    }

    /// A Stack's effects go on its composed picture: VHS changes it, Drop Shadow shows around a zoomed out Stack.
    func testStackEffectsChangeItsPicture() {
        let under = stripes()
        let comp = FrameCompositor()
        var st = ClipStack(clipIDs: [UUID()])
        func draw(_ s: ClipStack) -> CIImage {
            var masked = false
            let l = StackStore.Layer(id: s.id, start: 0, duration: 4, stack: s)
            return comp.stackLayer(under, l, t: 1, size: size, preview: false, hasOverlays: false,
                                   video: { _ in nil }, masked: &masked)
        }
        let plain = draw(st)
        st.fx = ClipFX.factory(.vhs)
        XCTAssertNotEqual(row(draw(st)), row(plain))

        // zoomed out: the edge around it is the background, the shadow darkens part of it... and on a white
        // background a drop shadow is darker than without
        st.fx = nil
        st.transform.scale = 0.6
        StackStore.shared.update({ var p = Project(name: "bg"); p.background = [1, 1, 1]; return p }())
        defer { StackStore.shared.update(Project(name: "reset")) }
        let small = draw(st)
        st.fx = ClipFX.factory(.dropShadow)
        st.fx?.shadow?.opacity = 1
        let shadowed = draw(st)
        let a = sum(small), b = sum(shadowed)
        XCTAssertLessThan(b, a)
    }

    // MARK: Helpers

    private func stillClip() async throws -> Clip {
        let s = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: s).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: s))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("adjfx-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 4)
    }

    /// Red and white stripes across the whole frame (a shake or a blocky look shows on them).
    private func stripes() -> CIImage {
        let img = UIGraphicsImageRenderer(size: size).image { c in
            for k in 0..<10 {
                (k % 2 == 0 ? UIColor.red : UIColor.white).setFill()
                c.fill(CGRect(x: CGFloat(k) * 10, y: 0, width: 10, height: 100))
            }
        }
        return CIImage(image: img)!.cropped(to: CGRect(origin: .zero, size: size))
    }

    private func row(_ img: CIImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 100 * 4)
        ctx.render(img, toBitmap: &px, rowBytes: 400, bounds: CGRect(x: 0, y: 50, width: 100, height: 1), format: .RGBA8,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px
    }

    private func sum(_ img: CIImage) -> Int {
        var px = [UInt8](repeating: 0, count: 100 * 100 * 4)
        ctx.render(img, toBitmap: &px, rowBytes: 400, bounds: CGRect(origin: .zero, size: size), format: .RGBA8,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px.reduce(0) { $0 + Int($1) }
    }

    private func pixel(_ img: CIImage, _ x: Int, _ y: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return px
    }
}

private extension ClipStack {
    func with(id: UUID) -> ClipStack { var s = self; s.id = id; return s }
}
