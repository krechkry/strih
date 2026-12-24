import UIKit
import XCTest
@testable import Bombocut

/// Copy properties anywhere (iOS 1.5 24, Krystof 2026-12-15): Apply to between clips, layers (texts, pictures,
/// videos, adjustment layers) and Stacks. Each target takes what it can, the rest is left out.
@MainActor
final class CopyAnywhereTests: XCTestCase {
    override func setUp() {
        super.setUp()
        for k in FXKind.allCases { UserDefaults.standard.removeObject(forKey: "fxLast." + k.rawValue) }
    }

    private func stillClip() async throws -> Clip {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("copyany-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 4)
    }

    // MARK: Who takes what (pure)

    func testWhoTakesWhat() {
        var p = Project(name: "rules")
        let clip = Clip(mediaFile: "a.mov", sourceDuration: 4)
        let text = Overlay(kind: .text("Hi"), start: 0, duration: 2)
        let pic = Overlay(kind: .image(file: "x.png"), start: 0, duration: 2)
        let adj = Overlay(kind: .adjustment, start: 0, duration: 2)
        p.clips = [clip]
        p.overlays = [text, pic, adj]
        p.stacks = [ClipStack(clipIDs: [clip.id])]
        func takes(_ prop: CopyProp, _ ref: ItemRef, fxs: [FXKind] = []) -> Bool {
            var x = CopyPayload(prop: prop)
            x.fxs = fxs.map(ClipFX.factory)
            return CrossCopy.canTake(x, ref, in: p)
        }
        // effects: whatever fits there
        XCTAssertTrue(takes(.fx, .overlay(adj.id), fxs: [.vhs, .censor]))
        // since iOS 1.5.2 28 an adjustment layer takes Censor and the time effects too; never the shadows
        XCTAssertTrue(takes(.fx, .overlay(adj.id), fxs: [.censor, .stopMotion]))
        XCTAssertFalse(takes(.fx, .overlay(adj.id), fxs: [.dropShadow, .contactShadow]))
        XCTAssertFalse(takes(.fx, .overlay(text.id), fxs: [.vhs]))
        XCTAssertTrue(takes(.fx, .stack(p.stacks[0].id), fxs: [.dropShadow]))
        XCTAssertFalse(takes(.fx, .stack(p.stacks[0].id), fxs: [.slowShutter]))
        // the rest by what each item has
        XCTAssertFalse(takes(.filter, .overlay(text.id)))
        XCTAssertTrue(takes(.filter, .overlay(adj.id)))
        XCTAssertFalse(takes(.crop, .overlay(text.id)))
        XCTAssertTrue(takes(.crop, .overlay(pic.id)))
        XCTAssertFalse(takes(.transform, .overlay(adj.id)))
        XCTAssertFalse(takes(.motionBlur, .overlay(pic.id)))
        XCTAssertTrue(takes(.motionBlur, .stack(p.stacks[0].id)))
        XCTAssertFalse(takes(.volume, .overlay(pic.id)))
        XCTAssertTrue(takes(.adjust, .overlay(text.id)))
        XCTAssertTrue(takes(.anim, .clip(clip.id)))
    }

    func testEveryPanelKindThatCrossesHasAProperty() {
        typealias K = EditorModel.ApplyKind
        let crossing: [K] = [.fx, .overlayFX, .adjust, .overlayAdjust, .filter, .overlayFilter, .crop, .overlayCrop,
                             .transform, .overlayTransform, .animation, .mask, .overlayMask, .motionBlur, .volume, .autoZoom, .audioFX]
        for k in crossing { XCTAssertNotNil(k.copyProp, "\(k)") }
        // these stay within their own type
        for k: K in [.speed, .overlaySpeed, .speech, .cut, .captions, .textFont, .textStyle, .soundFade, .soundAudioFX, .stack, .stackLayers] {
            XCTAssertNil(k.copyProp, "\(k)")
        }
    }

    // MARK: In the editor

    /// Krystof's case: a clip with a stack of effects, copied onto an adjustment layer (it didn't go before).
    func testClipEffectsOntoAnAdjustmentLayer() async throws {
        var p = Project(name: "fx to adjustment")
        p.clips = [try await stillClip()]
        p.clips[0].fxs = [ClipFX.factory(.vhs), ClipFX.factory(.censor), ClipFX.factory(.dropShadow), ClipFX.factory(.lowQuality)]
        p.overlays = [Overlay(kind: .adjustment, start: 0, duration: 4), Overlay(kind: .text("Hi"), start: 0, duration: 4)]
        let (adj, text) = (p.overlays[0].id, p.overlays[1].id)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        func fxs(_ id: UUID) -> [FXKind] { model.project.overlays.first { $0.id == id }?.fxs.map(\.kind) ?? [] }
        model.selectedClipID = p.clips[0].id

        model.startPick(.fx)
        model.togglePick(adj)
        model.togglePick(text)     // a text takes Censor Blur, Drop Shadow and Low Quality (not VHS)
        model.finishPick(apply: true)
        // an adjustment layer takes Censor since iOS 1.5.2 28 (on the frame under it); a shadow is left out
        XCTAssertEqual(fxs(adj), [.vhs, .censor, .lowQuality])
        XCTAssertEqual(fxs(text), [.censor, .dropShadow, .lowQuality])
        model.undo()
        XCTAssertEqual(fxs(adj), [])
        XCTAssertEqual(fxs(text), [])
    }

    /// And the other way: an adjustment layer's effects onto a clip and a Stack, Adjust from a layer onto a clip.
    func testAdjustmentLayerAndStackAsSources() async throws {
        var p = Project(name: "sources")
        p.clips = [try await stillClip(), try await stillClip(), try await stillClip()]
        p.stacks = [ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])]
        var adj = Overlay(kind: .adjustment, start: 0, duration: 4)
        adj.fxs = [ClipFX.factory(.dadcam)]
        adj.effects.saturation = -1
        p.overlays = [adj]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = adj.id

        model.startPick(.overlayFX)
        model.togglePick(p.clips[0].id)
        model.togglePick(p.stacks[0].id)
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.clips[0].fxs.map(\.kind), [.dadcam])
        XCTAssertEqual(model.project.stacks[0].fxs.map(\.kind), [.dadcam])

        model.startPick(.overlayAdjust)
        model.togglePick(p.clips[0].id)
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.clips[0].effects.saturation, -1)

        // a Stack's effects: All goes to every Stack only (here the only other one is none)
        model.selectedStackID = p.stacks[0].id
        XCTAssertEqual(model.applySource(.fx), p.stacks[0].id)
        XCTAssertEqual(model.applySameTypeCount(.fx), 1)
        XCTAssertGreaterThan(model.applyTakersCount(.fx), 1)   // clips and the adjustment layer can take it
    }

    /// Transform has Apply to on clips and Stacks too (Krystof 2026-12-15).
    func testTransformApplyTo() async throws {
        var p = Project(name: "transform")
        p.clips = [try await stillClip(), try await stillClip()]
        p.clips[0].transform = ClipTransform(x: 0.2, y: -0.1, scale: 0.5, rotation: 0.3)
        p.overlays = [Overlay(kind: .image(file: "x.png"), start: 0, duration: 2), Overlay(kind: .adjustment, start: 0, duration: 2)]
        let (pic, adj) = (p.overlays[0].id, p.overlays[1].id)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id
        model.scrub(to: 1)

        model.applyToAll(.transform)
        XCTAssertEqual(model.project.clips[1].transform, p.clips[0].transform)
        XCTAssertEqual(model.project.overlays.first { $0.id == pic }?.transform, ClipTransform())   // All: clips only

        model.startPick(.transform)
        model.togglePick(adj)              // an adjustment layer has no placement: not picked, a note says why
        XCTAssertEqual(model.pick?.picked, [])
        model.togglePick(pic)
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.overlays.first { $0.id == pic }?.transform, p.clips[0].transform)
    }
}
