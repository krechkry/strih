import XCTest
@testable import Bombocut

/// Following, sticking to a place, areas and crops: the same change for the window and for a model.
final class FollowTests: XCTestCase {
    private func samples(_ a: Double, _ b: Double) -> [TrackSample] { stride(from: a, through: b, by: 0.1).map { TrackSample(t: $0, x: 0.3 + 0.05 * ($0 - a), y: 0.4, w: 0.1, h: 0.2) } }

    func testCommands() throws {
        var d = EditTests.doc()
        let c = d.project.clips[0], l = UUID()
        let t = Tracking(samples: samples(c.inPoint, c.outPoint), mode: .center, anchor: c.inPoint)
        let long = EditCommand.Stretch(first: c.id, from: c.inPoint, last: c.id, to: c.outPoint)
        var a = AdjustArea(shape: .ellipse)
        a.feather = 0.4
        var crop = CropRect()
        (crop.kind, crop.points, crop.closed) = (.curve, [CropPoint(x: 0.1, y: 0.1), CropPoint(x: 0.9, y: 0.2), CropPoint(x: 0.5, y: 0.9)], true)
        let was = d.project
        try d.perform([.track(clip: c.id, t), .layer(new: l, over: long), .area(layer: l, a, place: nil), .crop(of: c.id, crop)], what: "x")
        XCTAssertEqual(d.project.clips[0].tracking?.samples.count, t.samples.count)
        XCTAssertEqual(d.project.clips[0].crop?.points.count, 3)
        let o = try XCTUnwrap(d.project.overlays.first { $0.id == l })
        XCTAssertEqual(o.area, a)
        XCTAssertEqual(o.transform.scale, AdjustArea.startScale)   // a drawn one starts in the middle
        // what the file keeps is what the phone reads
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(d.project))
        XCTAssertEqual(back.overlays.first { $0.id == l }?.area, a)
        XCTAssertEqual(back.clips[0].tracking, d.project.clips[0].tracking)
        // a text sticks and lets go
        let text = try XCTUnwrap(d.project.overlays.first(where: \.isText)?.id)
        let pin = OverlayPin(media: c.mediaFile, ref: c.inPoint, samples: [PinSample(t: 0, x: 0.5, y: 0.5, a: 0, z: 0), PinSample(t: 9, x: 0.6, y: 0.5, a: 0, z: 0)], box: CGSize(width: 0.1, height: 0.1))
        try d.perform([.stick(layer: text, pin)], what: "x")
        XCTAssertNotNil(d.project.overlays.first { $0.id == text }?.pin)
        try d.perform([.stick(layer: text, nil), .track(clip: c.id, nil), .crop(of: c.id, nil), .area(layer: l, nil, place: nil)], what: "x")
        XCTAssertNil(d.project.overlays.first { $0.id == text }?.pin)
        XCTAssertNil(d.project.clips[0].crop)
        for bad: EditCommand in [.area(layer: text, a, place: nil), .track(clip: c.id, Tracking(samples: [])), .crop(of: l, crop), .area(layer: l, AdjustArea(shape: .people), place: ClipTransform())] {
            XCTAssertThrowsError(try d.perform([bad], what: "x"), "\(bad)")
        }
        try d.undo(); try d.undo(); try d.undo()
        XCTAssertEqual(d.project.clips, was.clips)
    }

    @MainActor func testWritten() async throws {
        var d = EditTests.doc()
        func edit(_ list: [[String: Any]]) async throws { try d.perform(try await EditInput.read(list, d, why: false).steps.map(\.command), what: "x") }
        try await edit([["do": "crop", "clip": "c1", "left": 0.1, "right": 0.2, "round": 0.3], ["do": "crop", "clip": "c2", "points": [[0.1, 0.1], [0.9, 0.1], [0.5, 0.8]], "smooth": true, "soft": 0.2]])
        XCTAssertEqual(d.project.clips[0].crop?.right, 0.2)
        XCTAssertEqual(d.project.clips[1].crop?.kind, .curve)
        XCTAssertEqual(d.project.clips[1].crop?.choppy, false)
        XCTAssertEqual(d.project.clips[1].crop?.feather, 0.2)
        try await edit([["do": "adjust", "part": [0.5, 1.5], "set": ["exposure": 0.2], "as": "g"], ["do": "area", "layer": "g", "shape": "ellipse", "x": 0.4, "y": 0.3, "w": 0.2, "h": 0.5]])
        let o = try XCTUnwrap(d.project.overlays.first(where: \.isAdjustment))
        XCTAssertEqual(o.area?.shape, .ellipse)
        XCTAssertEqual(o.transform.x, -0.1, accuracy: 1e-9)
        XCTAssertEqual(o.transform.scale * o.transform.stretchX, 0.2, accuracy: 1e-9)
        XCTAssertTrue(DocText(doc: d).timeline(d.project).contains("only on ellipse"))
        try await edit([["do": "crop", "clip": "c1", "off": true]])
        XCTAssertNil(d.project.clips[0].crop)
        for bad: [String: Any] in [["do": "crop", "clip": "c1", "left": 0.8, "right": 0.5], ["do": "crop", "clip": "c1", "points": [[0.1, 0.1]]], ["do": "track", "clip": "c1", "follow": "center"], ["do": "stick", "layer": d.name(o.id), "position": true]] {
            do { try await edit([bad]); XCTFail("\(bad)") } catch {}
        }
    }

    /// From the footage to the picture of the video and back, zoomed, moved, turned and mirrored.
    func testSight() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.aspect = 16.0 / 9
        c.fill = true
        (c.transform.scale, c.transform.x, c.transform.y, c.transform.rotation) = (1.4, 0.1, -0.2, 0.3)
        c.crop = { var r = CropRect(); r.flipX = true; return r }()
        var p = Project(name: "x")
        p.clips = [c]
        p.canvas = Canvas(ratioW: 9, ratioH: 16)
        let q = try XCTUnwrap(p.sight(c.id, at: 1))
        for x in [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.9, y: 0.8)] {
            let y = q.own(q.seen(x))
            XCTAssertEqual(y.x, x.x, accuracy: 1e-9); XCTAssertEqual(y.y, x.y, accuracy: 1e-9)
        }
        let mid = q.seen(CGPoint(x: 0.5, y: 0.5)), b = q.box(aspect: p.canvas.aspect)
        XCTAssertEqual(mid.x, 0.6, accuracy: 1e-6); XCTAssertEqual(mid.y, 0.3, accuracy: 1e-6)
        XCTAssertEqual(b.turn, 0.3, accuracy: 1e-6)
        XCTAssertEqual(b.h, 1.4, accuracy: 1e-6)
    }

    /// Something sticks to footage on a higher track too, not only on the first one.
    func testPinOverHigherTrack() throws {
        var base = Clip(mediaFile: "a.mov", sourceDuration: 10), up = Clip(mediaFile: "b.mov", sourceDuration: 10)
        (base.aspect, up.aspect) = (16.0 / 9, 16.0 / 9)
        (up.inPoint, up.outPoint) = (2, 6)
        var p = Project(name: "x")
        p.canvas = Canvas(ratioW: 16, ratioH: 9)
        p.clips = [base]
        var v = Overlay.of(up, at: 1, canvas: p.canvas.aspect)
        v.track = 1
        var t = Overlay(kind: .text("x"), start: 1.5, duration: 2)
        t.track = 0
        t.pin = OverlayPin(media: "b.mov", ref: 2.5, samples: [PinSample(t: 2, x: 0.5, y: 0.5, a: 0, z: 0), PinSample(t: 6, x: 0.9, y: 0.5, a: 0, z: 0)], box: CGSize(width: 0.1, height: 0.1))
        p.overlays = [v, t]
        let path = try XCTUnwrap(PinPath.make(t, in: p, canvasAspect: p.canvas.aspect) { $0.lookState }.path)
        let a = path.apply(ClipTransform(), at: 1.5, aspect: p.canvas.aspect), b = path.apply(ClipTransform(), at: 3.5, aspect: p.canvas.aspect)
        XCTAssertEqual(a.x, 0, accuracy: 1e-3)      // the frame it was picked on
        XCTAssertEqual(b.x, 0.2, accuracy: 1e-3)    // two seconds further
        // the highest footage under it is found, never the thing itself
        XCTAssertEqual(p.footage(at: 2, CGPoint(x: 0.5, y: 0.5), under: t.id)?.id, up.id)
        XCTAssertEqual(p.footage(at: 2, CGPoint(x: 0.5, y: 0.5), under: v.id)?.id, base.id)
        XCTAssertEqual(p.footage(at: 0.5, CGPoint(x: 0.5, y: 0.5), under: t.id)?.id, base.id)
    }

    func testJoined() {
        var t = Tracking(samples: samples(0, 2), anchor: 1)
        t = t.joined([TrackSample(t: 1.5, x: 0.9, y: 0.4, w: 0.1, h: 0.1), TrackSample(t: 1.5, x: 0.9, y: 0.4, w: 0.1, h: 0.1)], over: 1...2)
        XCTAssertEqual(t.samples.last?.x, 0.9)
        XCTAssertEqual(t.samples.filter { $0.t >= 1 }.count, 1)
        XCTAssertEqual(t.samples.map(\.t), t.samples.map(\.t).sorted())
    }

    func testSteady() throws {
        var d = EditTests.doc()
        let c = d.project.clips[0]
        let st = Stabilization(strength: 0.4, path: [PathSample(t: 0, x: 0, y: 0, a: 0, z: 0), PathSample(t: 1, x: 0.1, y: 0, a: 0, z: 0)], mode: .smooth, maxZoom: 0.2)
        try d.perform([.steady(clip: c.id, st)], what: "x")
        XCTAssertEqual(d.project.clips[0].stabilization?.maxZoom, 0.2)
        XCTAssertTrue(DocText(doc: d).timeline(d.project).contains("stabilized"))
        try d.perform([.steady(clip: c.id, nil)], what: "x")
        XCTAssertNil(d.project.clips[0].stabilization)
    }

    /// What only completes the last change goes back with it, and what was taken back stays there to be done again.
    func testFill() throws {
        var d = EditTests.doc()
        let was = d.project.clips, id = was[0].id
        try d.change("a", still: true) { $0.clips[0].volume = 0.5 }
        try d.fill("b") { $0.clips[0].fadeIn = 0.3 }
        XCTAssertEqual(d.project.clips[0].fadeIn, 0.3)
        try d.undo()
        XCTAssertEqual(d.project.clips, was)
        try d.fill("c") { $0.clips[0].fadeOut = 0.2 }
        XCTAssertTrue(d.canRedo)
        _ = try d.redo()
        XCTAssertEqual(d.project.clips.first { $0.id == id }?.volume, 0.5)
        XCTAssertEqual(d.project.clips.first { $0.id == id }?.fadeIn, 0.3)
    }
    /// A picture or a text of a layer lies where its placement says.
    func testSightOfLayer() throws {
        var t = ClipTransform(x: 0.1, y: -0.1, scale: 2, rotation: 0)
        let q = try XCTUnwrap(Sight(base: CGSize(width: 0.2, height: 0.1), t, flip: (1, 1), canvas: Canvas(ratioW: 16, ratioH: 9)))
        let r = q.seen(CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(r.midX, 0.6, accuracy: 1e-9); XCTAssertEqual(r.midY, 0.4, accuracy: 1e-9); XCTAssertEqual(r.width, 0.4, accuracy: 1e-9)
        t.rotation = .pi / 2
        let turned = try XCTUnwrap(Sight(base: CGSize(width: 0.2, height: 0.1), t, flip: (-1, 1), canvas: Canvas(ratioW: 16, ratioH: 9)))
        XCTAssertEqual(turned.seen(CGPoint(x: 0.5, y: 0.5)).x, 0.6, accuracy: 1e-9)
    }

    /// A clip on a higher track takes a filter, colors and effects by its name, as one on the first track.
    func testLooksOnHigherTrack() throws {
        var p = Project(name: "x")
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.aspect = 1.5
        p.clips = [c]
        var o = Overlay.of(c, at: 1, canvas: p.canvas.aspect)
        o.id = UUID()
        p.overlays = [o]
        var e = Effects()
        e.exposure = 0.3
        for x: EditCommand in [.filter(clip: o.id, LookFilter(id: "bw")), .adjust(clip: o.id, e), .effects(clip: o.id, [.factory(.vhs)])] { try p.apply(x) }
        let now = try XCTUnwrap(p.clipAnywhere(o.id))
        XCTAssertEqual(now.filter?.id, "bw"); XCTAssertEqual(now.effects.exposure, 0.3); XCTAssertEqual(now.fxs.map(\.kind), [.vhs])
        XCTAssertNil(p.clips[0].filter)
    }
}
