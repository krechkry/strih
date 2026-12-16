import CoreImage
import UIKit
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
        mid.fx = ClipFX.factory(.censor)
        var sp = SpeechFX()
        sp.denoise = 0.7
        mid.speech = sp
        mid.fadeIn = 0.5
        mid.fadeOut = 0.3
        mid.pitchCorrect = false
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

        XCTAssertEqual(o.speech?.denoise ?? 0, 0.7, accuracy: 1e-9)
        XCTAssertEqual(o.fades.in, 0.5, accuracy: 1e-9)
        XCTAssertFalse(o.keepsPitch)
        let saved = try! JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(saved, o)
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
        XCTAssertEqual(back.fx?.kind, .censor)
        XCTAssertEqual(back.speech, sp)
        XCTAssertEqual(back.fadeIn, 0.5, accuracy: 1e-9)
        XCTAssertEqual(back.fadeOut, 0.3, accuracy: 1e-9)
        XCTAssertFalse(back.pitchCorrect)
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
        // 1.5: Mosaic became Censor Blur (an area, found on people), so a whole-picture effect: Low Quality
        var low = plain
        low.fx = ClipFX.factory(.lowQuality)
        XCTAssertNotEqual(render(low, at: 0.5), still, "Low Quality changes it")
    }

    /// Reverse on a layer: the reversed copy plays its part backwards, and Forward brings back the same part, also
    /// after a trim made while reversed and with a speed curve.
    func testLayerReverseMath() {
        var o = Overlay(kind: .video(file: "f.mov", sourceDuration: 10, inPoint: 2), start: 1, duration: 2)
        o.speed = 1.5
        XCTAssertEqual(o.reverseSpan!.from, 2, accuracy: 1e-9)
        XCTAssertEqual(o.reverseSpan!.to, 5, accuracy: 1e-9)
        let r = o.reversing(to: "r.mov", length: 3)
        XCTAssertEqual(r.reversed?.mediaFile, "f.mov")
        XCTAssertEqual(Set(r.allMediaFiles), ["r.mov", "f.mov"])
        guard case .video(let rf, let rd, let ri) = r.kind else { return XCTFail() }
        XCTAssertEqual(rf, "r.mov"); XCTAssertEqual(rd, 3); XCTAssertEqual(ri, 0, accuracy: 1e-9)
        XCTAssertEqual(r.sourceTime(at: r.end), 3, accuracy: 1e-9)
        XCTAssertEqual(r.unreversed().kind, o.kind)
        XCTAssertNil(r.unreversed().reversed)
        // the first half second cut off while reversed: that is the original's last 0.75 s of source
        let cut = r.trimmed(head: 0.5, tail: 0)!
        guard case .video(_, _, let fin) = cut.unreversed().kind else { return XCTFail() }
        XCTAssertEqual(fin, 2, accuracy: 1e-9)
        XCTAssertEqual(cut.unreversed().sourceTime(at: cut.end), 4.25, accuracy: 1e-9)

        // with a speed curve over 2...6 s, the layer playing from 3 s on
        var c = Overlay(kind: .video(file: "f.mov", sourceDuration: 10, inPoint: 3), start: 0, duration: 1)
        c.speedCurve = [SpeedPoint(t: 0, v: 0.5), SpeedPoint(t: 1, v: 2)]
        c.curveIn = 2
        c.curveSpan = 4
        XCTAssertTrue(c.isCurved)
        let cr = c.reversing(to: "r.mov", length: 4)
        XCTAssertEqual(cr.curveIn, 0); XCTAssertEqual(cr.curveSpan, 4)
        XCTAssertEqual(cr.speedCurve, Clip.mirrored(c.speedCurve))
        let back = cr.unreversed()
        guard case .video(_, _, let bi) = back.kind, case .video(_, _, let ci) = c.kind else { return XCTFail() }
        XCTAssertEqual(bi, ci, accuracy: 1e-6)
        XCTAssertEqual(back.curveIn!, 2, accuracy: 1e-9)
        XCTAssertEqual(back.speedCurve, c.speedCurve)
    }

    /// Freeze on a layer: the frame becomes a 2 s picture between the two halves, the second half moves on.
    func testLayerFreeze() async throws {
        let size = CGSize(width: 320, height: 180)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let video = try await StillVideo.make(from: img.cgImage!)
        let info = try await Media.probe(video)
        var p = Project(name: "Freeze")
        p.clips = [StillVideo.clip(video, size: info.size, duration: 6)]
        var o = Overlay(kind: .video(file: video.lastPathComponent, sourceDuration: info.duration, inPoint: 0),
                        start: 1, duration: 1.5)
        o.aspect = 16.0 / 9
        o.transform = ClipTransform(x: 0.2, y: 0, scale: 0.8, rotation: 0)
        p.overlays = [o]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectOverlay(o.id)
        model.scrub(to: 1.5)
        model.freezeOverlay()
        for _ in 0..<100 where model.freezing { try await Task.sleep(for: .milliseconds(50)) }
        let list = model.project.overlays.sorted { $0.start < $1.start }
        XCTAssertEqual(list.count, 3)
        guard list.count == 3 else { return }
        XCTAssertEqual(list[0].end, 1.5, accuracy: 0.05)
        guard case .image(let file) = list[1].kind else { return XCTFail("no held picture") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: Paths.mediaURL(file).path))
        XCTAssertEqual(list[1].start, list[0].end, accuracy: 0.001)
        XCTAssertEqual(list[1].duration, 2, accuracy: 0.001)
        XCTAssertEqual(list[1].transform.x, 0.2, accuracy: 0.001)
        XCTAssertEqual(list[2].start, list[1].end, accuracy: 0.001)
        XCTAssertTrue(list[2].kind.isVideo)
        XCTAssertEqual(list[0].duration + list[2].duration, 1.5, accuracy: 0.001)
    }

    /// Adjust keyframed on a layer like a clip's look: eased between keyframes, kept through splits and trims.
    func testLayerAdjustKeyframes() throws {
        var o = Overlay(kind: .video(file: "b.mov", sourceDuration: 10, inPoint: 0), start: 1, duration: 4)
        o.effects.exposure = 0.2
        // no keyframes: Adjust stays the fixed value
        o.changeEffects(at: 2) { $0.exposure = 0.3 }
        XCTAssertEqual(o.effects.exposure, 0.3, accuracy: 1e-9)
        XCTAssertTrue(o.keys.isEmpty)
        // placement keyframes at 0 and 4 s: an Adjust change at 3 s adds a keyframe holding it
        o.keys = [OverlayKey(t: 0, transform: ClipTransform(), opacity: 1, ease: .linear),
                  OverlayKey(t: 4, transform: ClipTransform(), opacity: 1, ease: .linear)]
        o.changeEffects(at: 3) { $0.exposure = 1 }
        XCTAssertEqual(o.keys.count, 3)
        XCTAssertTrue(o.keysHaveEffects)
        XCTAssertEqual(o.effects(at: 1).exposure, 0.3, accuracy: 1e-9)       // the first key: the layer's own
        XCTAssertEqual(o.effects(at: 3).exposure, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(o.effects(at: 2.5).exposure, 0.3)
        XCTAssertLessThan(o.effects(at: 2.5).exposure, 1)
        // a split keeps what shows at the cut on both sides
        let mid = o.effects(at: 2.5).exposure
        let (a, b) = EditorModel.overlayHalves(o, at: 2.5)!
        XCTAssertEqual(a.effects(at: 2.5).exposure, mid, accuracy: 1e-6)
        XCTAssertEqual(b.effects(at: 2.5).exposure, mid, accuracy: 1e-6)
        XCTAssertEqual(b.effects(at: 3).exposure, 1, accuracy: 1e-6)
        // a trimmed start too
        let cut = o.trimmed(head: 1, tail: 0)!
        XCTAssertEqual(cut.effects(at: 2).exposure, o.effects(at: 2).exposure, accuracy: 1e-6)
        // saved and opened again
        let saved = try JSONDecoder().decode(Overlay.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(saved, o)
    }

    /// The Adjust panel on a layer with keyframes changes the look at the playhead only.
    func testAdjustPanelKeysLayer() {
        var p = Project(name: "Adjust")
        p.clips = [clip("a.mov")]
        var o = Overlay(kind: .video(file: "b.mov", sourceDuration: 10, inPoint: 0), start: 0, duration: 4)
        o.keys = [OverlayKey(t: 0, transform: ClipTransform(), opacity: 1),
                  OverlayKey(t: 3, transform: ClipTransform(x: 0.2, y: 0, scale: 1, rotation: 0), opacity: 1)]
        p.overlays = [o]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectOverlay(o.id)
        model.scrub(to: 3)
        model.lookEditBegan()
        model.editLook { $0.effects.saturation = -0.5 }
        model.lookEditEnded()
        let n = model.project.overlays[0]
        XCTAssertEqual(n.keys.count, 2, "the keyframe there took it")
        XCTAssertEqual(n.effects(at: 3).saturation, -0.5, accuracy: 1e-9)
        XCTAssertEqual(n.effects(at: 0).saturation, 0, accuracy: 1e-9)
        XCTAssertEqual(model.adjustLook().effects.saturation, -0.5, accuracy: 1e-9)
        XCTAssertTrue(model.isKeyed(.saturation))
    }

    /// Remove silence on a video in an upper track: the pauses go, the pieces stay layers in its row one after
    /// another, and what comes later in that row moves up.
    func testLayerRemoveSilence() {
        var p = Project(name: "Silence")
        p.clips = [clip("a.mov")]
        var o = Overlay(kind: .video(file: "b.mov", sourceDuration: 10, inPoint: 0), start: 1, duration: 4)
        o.aspect = 16.0 / 9
        o.blend = .screen
        o.track = 0
        var later = Overlay(kind: .text("later"), start: 6, duration: 1)
        later.track = 0
        p.overlays = [o, later]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectOverlay(o.id)
        let targets = model.silenceTargets(all: false)
        XCTAssertEqual(targets.count, 1)
        XCTAssertEqual(targets[0].id, o.id)
        // loud for 1 s, quiet for 1.5 s, loud again (100 levels a second)
        let levels: [Float] = Array(repeating: -10, count: 100) + Array(repeating: -70, count: 150) + Array(repeating: -10, count: 150)
        model.silenceLevels[EditorModel.silenceKey(targets[0])] = levels
        var s = Silence.Settings()
        s.threshold = -40
        s.fade = 0
        model.removeSilence(targets, s)
        let row = model.project.overlays.filter { $0.track == 0 }.sorted { $0.start < $1.start }
        let videos = row.filter { $0.kind.isVideo }
        XCTAssertEqual(videos.count, 2)
        guard videos.count == 2 else { return }
        XCTAssertEqual(videos[0].id, o.id)
        XCTAssertEqual(videos[0].start, 1, accuracy: 0.01)
        XCTAssertEqual(videos[0].duration, 1.15, accuracy: 0.02)
        XCTAssertEqual(videos[1].start, videos[0].end, accuracy: 0.01)
        XCTAssertEqual(videos[1].duration, 1.6, accuracy: 0.02)
        XCTAssertEqual(videos[1].blend, .screen)
        guard case .video(_, _, let in1) = videos[1].kind else { return XCTFail() }
        XCTAssertEqual(in1, 2.4, accuracy: 0.02)
        let text = model.project.overlays.first { $0.isText }!
        XCTAssertEqual(text.start, 6 - 1.25, accuracy: 0.02)
    }

    /// The Stabilize panel's settings work on a video in an upper track.
    func testLayerStabilizeSettings() {
        var p = Project(name: "Stab")
        p.clips = [clip("a.mov")]
        var o = Overlay(kind: .video(file: "b.mov", sourceDuration: 10, inPoint: 0), start: 0, duration: 2)
        o.aspect = 4.0 / 3
        o.stabilization = Stabilization(strength: 0.6, path: [])
        p.overlays = [o]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.selectOverlay(o.id)
        XCTAssertEqual(model.editedAspect, 4.0 / 3, accuracy: 1e-9)
        XCTAssertNotNil(model.editedStabilization)
        model.liveEditBegan()
        model.editStabilization { $0.strength = 0.9 }
        model.liveEditEnded()
        XCTAssertEqual(model.project.overlays[0].stabilization?.strength ?? 0, 0.9, accuracy: 1e-9)
        model.removeStabilization()
        XCTAssertNil(model.project.overlays[0].stabilization)
    }
}
