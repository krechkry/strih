import UIKit
import XCTest
@testable import Bombocut

/// "Apply to" (All clips / Pick clips, and the same for layers and sounds), iOS 1.4.1. Krystof 2026-12-11: it said
/// done when it wasn't, a full mute above all, and with filters too. After it the targets hold exactly the
/// source's value, the edge values included (silent, the loudest, no filter, nothing on, 0), the preview is
/// built again where the sound changes, and the outcome (the toast) counts only what really changed.
@MainActor
final class ApplyToTests: XCTestCase {
    private static var still: Clip?

    private func stillClip() async throws -> Clip {
        if let c = Self.still { var n = c; n.id = UUID(); return n }
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("applyto-\(UUID().uuidString).png")
        try img.pngData()!.write(to: png)
        let video = try await StillVideo.make(fromImageAt: png)
        let info = try await Media.probe(video)
        let c = StillVideo.clip(video, size: info.size, duration: 2)
        Self.still = c
        return c
    }

    private func clips(_ n: Int) async throws -> [Clip] {
        var out: [Clip] = []
        for _ in 0..<n { out.append(try await stillClip()) }
        return out
    }

    // MARK: Volume

    func testFullMuteGoesToAllClipsAndBuildsThePreviewAgain() async throws {
        var p = Project(name: "Mute all")
        p.clips = try await clips(3)
        p.clips[0].volume = Gain.max
        p.clips[1].volume = 0
        p.clips[2].volume = 0.5
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[1].id

        let out = model.applyToAll(.volume)
        XCTAssertEqual(out, .init(changed: 2, eligible: 2))
        for c in model.project.clips { XCTAssertEqual(c.volume, 0) }
        // the sound is mixed when the video is built: a volume applied to others builds it again
        XCTAssertTrue(EditorModel.ApplyKind.volume.rebuilds)
        model.undo()
        XCTAssertEqual(model.project.clips[0].volume, Gain.max)
        XCTAssertEqual(model.project.clips[2].volume, 0.5)
    }

    func testLoudestVolumeGoesOnlyToThePickedClips() async throws {
        var p = Project(name: "Pick loud")
        p.clips = try await clips(4)
        for i in p.clips.indices { p.clips[i].volume = 0 }
        p.clips[0].volume = Gain.max
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id

        model.startPick(.volume)
        model.togglePick(p.clips[2].id)
        model.togglePick(p.clips[3].id)
        model.finishPick(apply: true)
        XCTAssertEqual(model.project.clips.map(\.volume), [Gain.max, 0, Gain.max, Gain.max])
    }

    func testNothingToChangeSaysSoAndMakesNoUndoStep() async throws {
        var p = Project(name: "Same")
        p.clips = try await clips(3)
        for i in p.clips.indices { p.clips[i].volume = 0 }
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id

        XCTAssertEqual(model.applyToAll(.volume), .init(changed: 0, eligible: 2))
        XCTAssertFalse(model.canUndo)
    }

    // MARK: Filters

    func testNoFilterTakesTheOthersOffAndAZeroStrengthFilterGoesAcross() async throws {
        var p = Project(name: "Filters")
        p.clips = try await clips(3)
        p.clips[1].filter = LookFilter(id: "bw")
        p.clips[2].filter = LookFilter(id: "bwPunch", strength: 0.4)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[0].id

        // no filter on, others have one: Apply to shows and takes them off
        XCTAssertEqual(model.filterApplyKind, .filter)
        XCTAssertTrue(model.othersHaveFilter(.filter))
        XCTAssertEqual(model.applyToAll(.filter)?.changed, 2)
        for c in model.project.clips { XCTAssertNil(c.filter) }
        XCTAssertFalse(model.othersHaveFilter(.filter))

        // a filter at 0 strength is still that filter
        model.setFilter(LookFilter(id: "bw", strength: 0))
        model.applyToAll(.filter)
        for c in model.project.clips { XCTAssertEqual(c.filter, LookFilter(id: "bw", strength: 0)) }
    }

    func testLayerFilterSkipsTextsInTheCountAndInThePick() async throws {
        var p = Project(name: "Layer filters")
        p.clips = try await clips(1)
        p.overlays = [Overlay(kind: .image(file: "a.png"), start: 0, duration: 2),
                      Overlay(kind: .image(file: "b.png"), start: 0, duration: 2),
                      Overlay(kind: .text("Hi"), start: 0, duration: 2)]
        p.overlays[1].filter = LookFilter(id: "bw")
        let (a, b, text) = (p.overlays[0].id, p.overlays[1].id, p.overlays[2].id)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        func layer(_ id: UUID) -> Overlay { model.project.overlays.first { $0.id == id }! }
        model.selectedOverlayID = a

        XCTAssertEqual(model.applyToAll(.overlayFilter), .init(changed: 1, eligible: 1))
        XCTAssertNil(layer(b).filter)

        model.startPick(.overlayFilter)
        model.togglePick(text)   // a text takes no filter: it can't be picked
        XCTAssertEqual(model.pick?.picked, [])
        model.finishPick(apply: false)
    }

    // MARK: Every clip panel

    /// Each clip panel's setting at an edge value on the source (the middle clip), something else on the others.
    func testEveryClipPanelGivesTheTargetsExactlyTheSourceValue() async throws {
        typealias Case = (kind: EditorModel.ApplyKind, source: (inout Clip) -> Void, other: (inout Clip) -> Void,
                          value: (Clip) -> AnyHashable)
        let cases: [Case] = [
            (.volume, { $0.volume = 0 }, { $0.volume = 1 }, { $0.volume }),
            (.motionBlur, { $0.motionBlurOn = false; $0.motionBlur = 0.01; $0.blurDirection = .both },
             { $0.motionBlurOn = true; $0.motionBlur = 1 },
             { [AnyHashable($0.motionBlurOn), AnyHashable($0.motionBlur), AnyHashable($0.blurDirection)] }),
            (.adjust, { $0.effects = Effects(); $0.effects.exposure = -1; $0.opacity = 0; $0.filter = nil },
             { $0.effects.exposure = 1; $0.opacity = 1; $0.filter = LookFilter(id: "bw") },
             { [AnyHashable($0.effects), AnyHashable($0.opacity), AnyHashable($0.filter)] }),
            (.speed, { $0.speed = 0.1; $0.speedCurve = nil; $0.pitchCorrect = false },
             { $0.speed = 4; $0.pitchCorrect = true },
             { [AnyHashable($0.speed), AnyHashable($0.speedCurve), AnyHashable($0.pitchCorrect)] }),
            (.mask, { $0.mask = nil }, { $0.mask = SubjectMask(kind: .person, blur: 1) }, { $0.mask }),
            (.animation, { $0.anim = AnimPair() }, { $0.anim.inAnim = .fade; $0.anim.outAnim = .pop }, { $0.anim }),
            (.autoZoom, { $0.autoZoom = nil }, { $0.autoZoom = AutoZoom() }, { $0.autoZoom }),
            (.crop, { $0.crop = nil }, { var r = CropRect(); r.left = 0.2; r.bottom = 0.1; $0.crop = r }, { $0.crop }),
            (.filter, { $0.filter = nil }, { $0.filter = LookFilter(id: "bw") }, { $0.filter }),
            (.fx, { $0.fx = nil }, { $0.fx = ClipFX.factory(.vhs) }, { $0.fx }),
        ]
        let base = try await clips(3)
        for t in cases {
            var p = Project(name: "Apply \(t.kind)")
            p.clips = base.map { var c = $0; c.id = UUID(); return c }
            t.other(&p.clips[0])
            t.other(&p.clips[2])
            t.source(&p.clips[1])
            let model = EditorModel(project: p, store: ProjectStore())
            model.selectedClipID = p.clips[1].id
            let out = model.applyToAll(t.kind)
            XCTAssertEqual(out?.changed, 2, "\(t.kind)")
            let want = t.value(model.project.clips[1])
            XCTAssertEqual(t.value(model.project.clips[0]), want, "\(t.kind)")
            XCTAssertEqual(t.value(model.project.clips[2]), want, "\(t.kind)")
            model.tearDown()
        }
    }

    func testNoTransitionGoesOnThePickedCuts() async throws {
        var p = Project(name: "Cuts")
        p.clips = try await clips(3)
        p.clips[2].cut = CutTransition()
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedClipID = p.clips[1].id

        // the first clip has no cut in front of it: only the last one can take it
        XCTAssertEqual(model.applyToAll(.cut), .init(changed: 1, eligible: 1))
        XCTAssertNil(model.project.clips[2].cut)
    }

    // MARK: Layers and sounds

    func testLayerPanelsGiveTheTargetsExactlyTheSourceValue() async throws {
        typealias Case = (kind: EditorModel.ApplyKind, source: (inout Overlay) -> Void, other: (inout Overlay) -> Void,
                          value: (Overlay) -> AnyHashable)
        let cases: [Case] = [
            (.overlayAdjust, { $0.effects = Effects(); $0.effects.saturation = -1 }, { $0.effects.saturation = 1 }, { $0.effects }),
            (.overlayMask, { $0.mask = nil }, { $0.mask = SubjectMask() }, { $0.mask }),
            (.overlayStyle, { $0.opacity = 0 }, { $0.opacity = 1 }, { $0.opacity }),
            (.overlayFX, { $0.fx = nil }, { $0.fx = ClipFX.factory(.mosaic) }, { $0.fx }),
            (.overlayCrop, { $0.crop = nil }, { var r = CropRect(); r.left = 0.3; $0.crop = r }, { $0.crop }),
            (.overlayFilter, { $0.filter = nil }, { $0.filter = LookFilter(id: "bw") }, { $0.filter }),
        ]
        let clip = try await stillClip()
        for t in cases {
            var p = Project(name: "Layers \(t.kind)")
            p.clips = [clip]
            p.overlays = (0..<3).map { k in Overlay(kind: .image(file: "\(k).png"), start: 0, duration: 2) }
            t.source(&p.overlays[0])
            t.other(&p.overlays[1])
            t.other(&p.overlays[2])
            let ids = p.overlays.map(\.id)
            let model = EditorModel(project: p, store: ProjectStore())
            func layer(_ id: UUID) -> Overlay { model.project.overlays.first { $0.id == id }! }
            model.selectedOverlayID = ids[0]
            XCTAssertEqual(model.applyToAll(t.kind)?.changed, 2, "\(t.kind)")
            let want = t.value(layer(ids[0]))
            XCTAssertEqual(t.value(layer(ids[1])), want, "\(t.kind)")
            XCTAssertEqual(t.value(layer(ids[2])), want, "\(t.kind)")
            model.tearDown()
        }
    }

    func testTextStyleAndFontGoToTheOtherTexts() async throws {
        var p = Project(name: "Texts")
        p.clips = [try await stillClip()]
        p.overlays = (0..<3).map { _ in Overlay(kind: .text("Hi"), start: 0, duration: 2) }
        p.overlays[0].style.size = 0.01
        p.overlays[0].style.tracking = 0
        let ids = p.overlays.map(\.id)
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        func layer(_ id: UUID) -> Overlay { model.project.overlays.first { $0.id == id }! }
        model.selectedOverlayID = ids[0]

        XCTAssertEqual(model.applyToAll(.textFont)?.changed, 2)
        for id in ids.dropFirst() { XCTAssertEqual(layer(id).style.size, 0.01) }
    }

    func testSoundFadesOfZeroGoToTheOtherSounds() async throws {
        var p = Project(name: "Sounds")
        p.clips = [try await stillClip()]
        p.audio = (0..<3).map { k in
            var a = AudioItem(file: "s\(k).m4a", name: "s\(k)", sourceDuration: 5, start: 0, duration: 2)
            a.fadeIn = 1
            a.fadeOut = 1
            return a
        }
        p.audio[0].fadeIn = nil
        p.audio[0].fadeOut = 0
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectedAudioID = p.audio[0].id

        XCTAssertEqual(model.applyToAll(.soundFade)?.changed, 2)
        for a in model.project.audio.dropFirst() {
            XCTAssertNil(a.fadeIn)
            XCTAssertEqual(a.fadeOut, 0)
        }
        XCTAssertTrue(EditorModel.ApplyKind.soundFade.rebuilds)
    }
}
