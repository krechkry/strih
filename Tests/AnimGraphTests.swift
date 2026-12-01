import XCTest
import AVFoundation
@testable import Bombocut

/// Mac graph editor (block 22): the Animation band draws what really plays. A value in the graph at any moment is
/// the value playback works out for that frame, keyframes sit where the clip shows them, and the band's edits keep
/// the keyframes in order.
final class AnimGraphTests: XCTestCase {
    /// Two clips, the second sped up and slowed down by a curve and animated by four keyframes with every shape.
    private func project(red: String = "a.mov", blue: String = "b.mov") -> Project {
        var p = Project(name: "anim")
        var a = Clip(mediaFile: red, sourceDuration: 2)
        a.outPoint = 2
        var b = Clip(mediaFile: blue, sourceDuration: 2)
        b.inPoint = 0.1
        b.outPoint = 1.9
        b.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.4, v: 2.2), SpeedPoint(t: 0.7, v: 0.5), SpeedPoint(t: 1, v: 1)]
        var k0 = Look(), k1 = Look(), k2 = Look(), k3 = Look()
        k0.transform = ClipTransform(x: -0.1, y: 0, scale: 1, rotation: 0)
        k1.transform = ClipTransform(x: 0.12, y: 0.05, scale: 1.6, rotation: 0.3)
        k1.opacity = 0.7
        k1.effects.exposure = 0.4
        k2.transform = ClipTransform(x: 0.05, y: -0.02, scale: 1.2, rotation: -0.1)
        k2.opacity = 0.4
        k3.transform = ClipTransform(x: 0, y: 0, scale: 0.8, rotation: 0)
        b.keyframes = [Keyframe(t: 0.3, look: k0, ease: .smooth),
                       Keyframe(t: 0.8, look: k1, ease: .bezier, easeDir: .out),
                       Keyframe(t: 1.2, look: k2, ease: .quad, easeDir: .in),
                       Keyframe(t: 1.7, look: k3, ease: .linear)]
        b.cut = CutTransition(kind: .fade, duration: 0.4)
        p.clips = [a, b]
        return p
    }

    /// What the compositor draws for clip i at timeline time t (`FrameCompositor.prepare`).
    private func played(_ p: Project, _ i: Int, at t: Double) -> Look {
        let c = p.clips[i]
        return c.lookState.look(atSource: c.retime.source(atLocal: t - p.clipStarts[i]))
    }

    func testGraphValuesAreWhatPlays() throws {
        let p = project()
        let tr = try XCTUnwrap(AnimTrack(project: p, target: .clip(p.clips[1].id)))
        XCTAssertEqual(tr.start, p.clipStarts[1], accuracy: 1e-9)
        XCTAssertEqual(tr.end, p.clipStarts[1] + p.clips[1].duration, accuracy: 1e-9)
        for ch in AnimChannel.all {
            for t in stride(from: tr.start, through: tr.end, by: 0.01) {
                XCTAssertEqual(tr.value(ch, at: t), ch.shown(played(p, 1, at: t)), accuracy: 1e-9, "\(ch.id) at \(t)")
            }
        }
        // the drawn points are those values too
        let scale = try XCTUnwrap(AnimChannel.named("scale"))
        for s in tr.samples(scale, from: tr.start - 1, to: tr.end + 1, step: 1.0 / 240) {
            XCTAssertEqual(s.v, scale.shown(played(p, 1, at: s.t)), accuracy: 1e-9)
        }
    }

    func testKeyframesSitWhereTheClipShowsThem() throws {
        let p = project()
        let c = p.clips[1]
        let tr = try XCTUnwrap(AnimTrack(project: p, target: .clip(c.id)))
        XCTAssertEqual(tr.keys.count, 4)
        for (k, key) in zip(c.keyframes, tr.keys) {
            // the frame at the key's time shows the key's own look
            XCTAssertEqual(key.time, p.clipStarts[1] + c.retime.local(atSource: k.t), accuracy: 1e-9)
            XCTAssertEqual(c.retime.source(atLocal: key.time - p.clipStarts[1]), k.t, accuracy: 1e-6)
            XCTAssertEqual(tr.look(at: key.time).transform.scale, k.look.transform.scale, accuracy: 1e-6)
        }
        // only what changes gets a row, the speed curve first
        let ids = tr.animated.map(\.id)
        XCTAssertEqual(ids.first, "speed")
        XCTAssertTrue(ids.contains("scale") && ids.contains("x") && ids.contains("opacity") && ids.contains("fx.exposure"))
        XCTAssertFalse(ids.contains("tiltX") || ids.contains("fx.grain"))
    }

    func testSpeedGraphIsTheCurveThatPlays() throws {
        let p = project()
        let c = p.clips[1]
        let tr = try XCTUnwrap(AnimTrack(project: p, target: .clip(c.id)))
        let s = try XCTUnwrap(tr.speed)
        XCTAssertEqual(s.length, c.duration, accuracy: 1e-9)
        // the points land on their frames
        for pt in c.speedCurve! {
            let src = c.inPoint + pt.t * (c.outPoint - c.inPoint)
            XCTAssertEqual(s.time(pt.t), p.clipStarts[1] + c.retime.local(atSource: src), accuracy: 1e-9)
        }
        // the drawn speed is the curve the clip's pieces are made from (they hold it within a few percent)
        let rt = c.retime
        for t in stride(from: tr.start + 0.05, to: tr.end - 0.05, by: 0.02) {
            let drawn = tr.value(AnimChannel.speed, at: t)
            XCTAssertEqual(drawn, SpeedCurve.value(c.speedCurve!, at: s.along(t)), accuracy: 1e-9)
            XCTAssertEqual(rt.speed(atLocal: t - tr.start) / drawn, 1, accuracy: 0.3, "at \(t)")
        }
    }

    func testLayerAndStackValuesAreWhatPlays() throws {
        var p = project()
        var o = Overlay(kind: .text("Hi"), start: 0.5, duration: 2)
        var a = OverlayKey(t: 0.2, transform: ClipTransform(x: 0.1, y: 0, scale: 1, rotation: 0), opacity: 1)
        a.ease = .bezier
        let b = OverlayKey(t: 1.5, transform: ClipTransform(x: -0.2, y: 0.1, scale: 2, rotation: 0.5), opacity: 0.3)
        o.keys = [a, b]
        p.overlays = [o]
        var st = ClipStack(clipIDs: p.clips.map(\.id))
        var l2 = Look()
        l2.transform.scale = 1.5
        st.keyframes = [Keyframe(t: 0.4, look: Look()), Keyframe(t: 2, look: l2, ease: .quad)]
        p.stacks = [st]
        let lt = try XCTUnwrap(AnimTrack(project: p, target: .overlay(o.id)))
        let stt = try XCTUnwrap(AnimTrack(project: p, target: .stack(st.id)))
        let span = try XCTUnwrap(p.stackTime(st))
        for t in stride(from: 0.0, through: 3.5, by: 0.01) {
            let pose = o.pose(at: t)
            XCTAssertEqual(lt.look(at: t).transform.x, pose.transform.x, accuracy: 1e-12)
            XCTAssertEqual(lt.look(at: t).opacity, pose.opacity, accuracy: 1e-12)
            XCTAssertEqual(stt.look(at: t).transform.scale, st.look(at: t - span.start).transform.scale, accuracy: 1e-12)
        }
        XCTAssertEqual(lt.keys[0].time, 0.7, accuracy: 1e-9)
        XCTAssertEqual(lt.keys[1].time, 2.0, accuracy: 1e-9)
    }

    func testMovingKeyframesKeepsThemInOrder() throws {
        var p = project()
        let id = p.clips[1].id
        let tr = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        let second = tr.keys[1]
        // far to the right: it stops before the third keyframe
        p.animMove(.clip(id), keys: [second.id], by: 10)
        var now = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        XCTAssertEqual(now.keys.map(\.id), tr.keys.map(\.id))
        XCTAssertEqual(now.keys[1].time, tr.keys[2].time - Project.animKeyGap, accuracy: 1e-3)
        // a value: only that one changes, by what was dragged
        let scale = try XCTUnwrap(AnimChannel.named("scale"))
        let x = try XCTUnwrap(AnimChannel.named("x"))
        p.animMove(.clip(id), keys: [second.id], by: 0, channel: scale, dv: 20)
        now = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        XCTAssertEqual(scale.shown(now.keys[1].look), scale.shown(second.look) + 20, accuracy: 1e-9)
        XCTAssertEqual(x.shown(now.keys[1].look), x.shown(second.look), accuracy: 1e-12)
        // the whole selection moves together and stays inside the clip
        p.animMove(.clip(id), keys: Set(tr.keys.map(\.id)), by: -10)
        now = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        XCTAssertGreaterThanOrEqual(now.keys[0].time, now.start - 1e-6)
        XCTAssertEqual(now.keys.map(\.time), now.keys.map(\.time).sorted())
    }

    func testShapeDeleteAndAdd() throws {
        var p = project()
        let id = p.clips[1].id
        let tr = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        p.animSetEase(.clip(id), keys: [tr.keys[0].id, tr.keys[2].id], .linear, .both)
        var now = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        XCTAssertEqual(now.keys.map(\.ease), [.linear, .bezier, .linear, .linear])
        XCTAssertNil(p.clips[1].keyframes[0].easeDir)
        // a new keyframe changes nothing on screen at its time
        let t = (tr.keys[1].time + tr.keys[2].time) / 2
        let before = now.look(at: t)
        let new = try XCTUnwrap(p.animAddKey(.clip(id), at: t))
        now = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        XCTAssertEqual(now.keys.count, 5)
        XCTAssertEqual(now.look(at: t).transform.scale, before.transform.scale, accuracy: 1e-4)
        XCTAssertEqual(now.keys[2].id, new)
        // all gone: the clip keeps the first deleted keyframe's look
        p.animDelete(.clip(id), keys: Set(now.keys.map(\.id)))
        XCTAssertTrue(p.clips[1].keyframes.isEmpty)
        XCTAssertEqual(p.clips[1].staticLook, tr.keys[0].look)
    }

    func testSpeedPointsMoveLikeInTheSpeedPanel() {
        let pts = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.5, v: 2), SpeedPoint(t: 1, v: 1)]
        // inner point: not past its neighbours
        let far = AnimSpeed.moved(pts, [1], du: 0.9, dy: 0)
        XCTAssertEqual(far[1].t, 1 - AnimSpeed.gap, accuracy: 1e-9)
        // the ends keep their place, only their speed changes (up = faster)
        let end = AnimSpeed.moved(pts, [0], du: 0.3, dy: -0.1)
        XCTAssertEqual(end[0].t, 0)
        XCTAssertGreaterThan(end[0].v, 1)
        XCTAssertEqual(AnimSpeed.deleted(pts, [0, 1, 2]).count, 2)
        let (added, i) = AnimSpeed.added(pts, at: 0.25)!
        XCTAssertEqual(added.count, 4)
        XCTAssertEqual(added[i].v, (SpeedCurve.value(pts, at: 0.25) * 100).rounded() / 100, accuracy: 1e-9)
        // the scale is the Speed panel's own
        for v in [0.05, 0.3, 1, 2.5, 15] {
            XCTAssertEqual(SpeedGraph.value(SpeedGraph.y(v)), v, accuracy: v * 1e-6)
            XCTAssertEqual(SpeedSheet.graphY(v), SpeedGraph.y(v))
        }
    }

    // MARK: Against the real composition (CI test clips)

    private func media() throws -> (red: String, blue: String) {
        guard let dir = ProcessInfo.processInfo.environment["BOMBOCUT_TEST_MEDIA"] else {
            throw XCTSkip("No test media (BOMBOCUT_TEST_MEDIA)")
        }
        Paths.ensure()
        try FileManager.default.createDirectory(at: Paths.media, withIntermediateDirectories: true)
        for name in ["test-red.mp4", "test-blue.mp4"] {
            let to = Paths.mediaURL(name)
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: dir).appendingPathComponent(name), to: to)
        }
        return ("test-red.mp4", "test-blue.mp4")
    }

    /// The composition's own instructions (what the player and export render from): for every frame of the
    /// animated clip, the look its layer works out equals the graph's value at that time.
    func testGraphMatchesTheBuiltComposition() async throws {
        let m = try media()
        let p = project(red: m.red, blue: m.blue)
        let id = p.clips[1].id
        let tr = try XCTUnwrap(AnimTrack(project: p, target: .clip(id)))
        let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, preview: true)
        let ins = built.videoComposition.instructions.compactMap { $0 as? ClipInstruction }
        var checked = 0
        for t in stride(from: tr.start, to: tr.end, by: 1.0 / 30) {
            let time = CMTime(seconds: t, preferredTimescale: 600)
            guard let i = ins.first(where: { $0.timeRange.containsTime(time) }),
                  let layer = i.layers.first(where: { $0.info.clipID == id }) else { continue }
            let info = layer.info
            let look = info.state.look(atSource: info.retime.source(atLocal: t - info.start))
            for ch in AnimChannel.all {
                XCTAssertEqual(tr.value(ch, at: t), ch.shown(look), accuracy: 1e-6, "\(ch.id) at \(t)")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 20)
    }
}
