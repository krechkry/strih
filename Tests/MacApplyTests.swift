import UIKit
import XCTest
@testable import Bombocut

/// 1.4.1 on the Mac (docs/mac.md block 36): "Apply to" with what only the Mac branch has (keyframed Adjust on layers,
/// locked rows, more clips selected), effects on layers from the workspace, the captions track menu's keys.
@MainActor
final class MacApplyTests: XCTestCase {
    private func stillClip() async throws -> Clip {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("macapply-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        return StillVideo.clip(video, size: info.size, duration: 2)
    }

    private func clips(_ n: Int) async throws -> [Clip] {
        let c = try await stillClip()
        return (0..<n).map { _ in var k = c; k.id = UUID(); return k }
    }

    private func key(_ t: Double, exposure: Double? = nil, crop: CropRect? = nil) -> OverlayKey {
        var k = OverlayKey(t: t, transform: ClipTransform(), opacity: 1)
        if let exposure { var e = Effects(); e.exposure = exposure; k.effects = e }
        k.crop = crop
        return k
    }

    func testKeyframedAdjustOfALayerGoesAcrossAsItShows() async throws {
        var p = Project(name: "Layer Adjust")
        p.clips = try await clips(3)
        var a = Overlay(kind: .image(file: "a.png"), start: 0, duration: 2)
        a.keys = [key(0, exposure: 0.2), key(2, exposure: 0.8)]
        var b = Overlay(kind: .image(file: "b.png"), start: 2, duration: 2)
        b.keys = [key(0, exposure: -1), key(1, exposure: -1)]
        p.overlays = [a, b]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = a.id
        model.scrub(to: 0)
        XCTAssertEqual(model.applyToAll(.overlayAdjust)?.changed, 1)
        let got = try XCTUnwrap(model.project.overlays.first { $0.id == b.id })
        for t in [2.0, 2.5, 3.5] { XCTAssertEqual(got.effects(at: t).exposure, 0.2, accuracy: 0.001) }
    }

    func testPlacementAppliedToALayerLeavesItsOwnAdjustAndCrop() async throws {
        var p = Project(name: "Layer Transform")
        p.clips = try await clips(3)
        var a = Overlay(kind: .image(file: "a.png"), start: 0, duration: 2)
        a.keys = [key(0, exposure: 0.9), key(1, exposure: 0.9)]
        a.keys[1].transform.x = 0.3
        var b = Overlay(kind: .image(file: "b.png"), start: 2, duration: 2)
        b.effects.exposure = -0.5
        p.overlays = [a, b]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = a.id
        _ = model.applyToAll(.overlayTransform)
        let got = try XCTUnwrap(model.project.overlays.first { $0.id == b.id })
        XCTAssertEqual(got.pose(at: 3).transform.x, 0.3, accuracy: 0.001)
        XCTAssertEqual(got.effects(at: 3).exposure, -0.5, accuracy: 0.001)
    }

    /// A layer keyframe holds both its Adjust (Mac branch) and its crop (1.4.1); a split keeps both.
    func testLayerKeyframeHoldsAdjustAndCropTogether() throws {
        var c = CropRect(); c.left = 0.4
        var o = Overlay(kind: .image(file: "a.png"), start: 0, duration: 4)
        o.keys = [key(0, exposure: 0, crop: CropRect()), key(4, exposure: 1, crop: c)]
        let (a, b) = try XCTUnwrap(EditorModel.overlayHalves(o, at: 2))
        for half in [a, b] {
            XCTAssertEqual(half.effects(at: 2).exposure, o.effects(at: 2).exposure, accuracy: 0.001)
            XCTAssertEqual(half.crop(at: 2)?.left ?? 0, o.crop(at: 2)?.left ?? -1, accuracy: 0.001)
        }
        let back = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back, o)
    }

    func testLockedRowsKeepTheirOwnSettings() async throws {
        var p = Project(name: "Locked")
        p.clips = try await clips(3)
        var a = Overlay(kind: .image(file: "a.png"), start: 0, duration: 2)
        a.fx = ClipFX.factory(.mosaic)
        a.track = 0
        var b = Overlay(kind: .image(file: "b.png"), start: 0, duration: 2)
        b.track = 1
        p.overlays = [a, b]
        let row = try XCTUnwrap(p.rowOfItems()[b.id])
        XCTAssertNotEqual(row, p.rowOfItems()[a.id])
        p.setTrackState(row) { $0.locked = true }
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedOverlayID = a.id
        XCTAssertEqual(model.applyToAll(.overlayFX), .init(changed: 0, eligible: 0))
        XCTAssertNil(model.project.overlays.first { $0.id == b.id }?.fx)
        // the clips' row isn't locked: clips still take a volume
        model.selectedOverlayID = nil
        model.selectedClipID = p.clips[0].id
        model.setVolume(0, live: false)
        XCTAssertEqual(model.applyToAll(.volume), .init(changed: 2, eligible: 2))
    }

    func testClipsSelectedWithCmdAreAlreadyPicked() async throws {
        var p = Project(name: "More")
        p.clips = try await clips(4)
        p.clips[0].volume = 0
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id
        model.extendSelection(to: p.clips[1].id, range: false)
        model.extendSelection(to: p.clips[3].id, range: false)
        model.startPick(.volume)
        XCTAssertEqual(model.pick?.picked, [p.clips[1].id, p.clips[3].id])
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.clips.map(\.volume), [0, 0, 1, 0])
    }

    func testWorkspaceEffectGoesOnTheSelectedLayer() async throws {
        var p = Project(name: "Layer effect")
        p.clips = try await clips(2)
        let text = Overlay(kind: .text("Hi"), start: 0, duration: 2)
        let pic = Overlay(kind: .image(file: "a.png"), start: 0, duration: 2)
        p.overlays = [text, pic]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        func fx(_ id: UUID) -> FXKind? { model.project.overlays.first { $0.id == id }?.fx?.kind }
        model.selectedOverlayID = text.id
        model.putEffect(.vhs)
        XCTAssertNil(fx(text.id))          // texts don't take the tape look
        model.putEffect(.dropShadow)
        XCTAssertEqual(fx(text.id), .dropShadow)
        model.putEffect(.dropShadow)
        XCTAssertNil(fx(text.id))          // a second click takes it off
        // dragged from the workspace onto the picture
        XCTAssertTrue(model.macDrop([DragItem.effect(FXKind.dadcam.rawValue).text], onLayer: pic.id, at: 0.5))
        XCTAssertEqual(fx(pic.id), .dadcam)
        XCTAssertEqual(model.selectedOverlayID, pic.id)
        XCTAssertFalse(model.macDrop([DragItem.effect(FXKind.vhs.rawValue).text], onLayer: text.id, at: 0.5))
    }

    func testCaptionTrackMenuFromTheKeyboard() async throws {
        var p = Project(name: "Tracks")
        p.clips = try await clips(1)
        p.captionTracks = [Captions(language: "cs", words: [], cues: [], style: CaptionStyle()), Captions(language: "en", words: [], cues: [], style: CaptionStyle())]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.startCaptionTrackPick()
        let n = model.project.captionTracks.count
        XCTAssertEqual(n, 2)
        model.stepCaptionTrackPick(-5)
        XCTAssertEqual(model.captionTrackPick?.choice, 0)
        model.stepCaptionTrackPick(1)
        XCTAssertEqual(model.captionTrackPick?.choice, 1)
        model.stepCaptionTrackPick(1)
        XCTAssertNil(model.captionTrackPick?.choice)   // New track, below the last one
        model.stepCaptionTrackPick(-1)
        XCTAssertEqual(model.captionTrackPick?.choice, 1)
    }
}
