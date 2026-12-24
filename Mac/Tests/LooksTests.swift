import XCTest
@testable import Bombocut

/// The look of things on every track, their keyframes and the box of a crop.
final class LooksTests: XCTestCase {
    /// V1: a (0 to 10), b (10 to 20). V2: up (12 to 18). A text from 2 to 6.
    private func start() -> (Project, a: UUID, b: UUID, up: UUID, text: UUID) {
        var p = Project(name: "x")
        var b = Clip(mediaFile: "b.mov", sourceDuration: 40)
        (b.inPoint, b.outPoint, b.speed) = (4, 24, 2)
        let a = Clip(mediaFile: "a.mov", sourceDuration: 10), up = Clip(mediaFile: "up.mov", sourceDuration: 6)
        p.clips = [a, b]
        var c = p.picture
        c.lanes[2] = [.clip(up, at: 12)]
        p.lay(c)
        let t = Overlay(kind: .text("x"), start: 2, duration: 4)
        p.overlays.append(t)
        return (p, a.id, b.id, up.id, t.id)
    }

    func testChangesWithoutKeyframesAreTheSameEverywhere() {
        var (p, a, b, up, text) = start()
        p.eachLook([a, b, up, text], at: 3) { $0.opacity = 0.5; $0.transform.x = 0.25 }
        for l in p.looks([a, b, up, text]) { XCTAssertEqual(l.opacity, 0.5); XCTAssertEqual(l.transform.x, 0.25, accuracy: 1e-9) }
        XCTAssertTrue([a, b, up, text].allSatisfy { !p.hasKeys($0) })
        p.eachLook([up]) { $0.blend = .screen; $0.effects.saturation = 1.5 }
        XCTAssertEqual(p.overlays.first { $0.id == up }?.blend, .screen)
        XCTAssertEqual(p.clipAnywhere(up)?.effects.saturation, 1.5)
        // the first track mixes with the background
        XCTAssertEqual(p.looks([a])[0].blend, .normal)
        XCTAssertNil(p.clips[0].blend)
        p.eachLook([a]) { $0.blend = .multiply }
        XCTAssertEqual(p.clips[0].blend, .multiply)
        XCTAssertEqual(p.looks([a])[0].blend, .multiply)
        p.eachLook([a]) { $0.blend = .normal }
        XCTAssertNil(p.clips[0].blend, "as if it never had one")
        // an adjustment layer has no picture to mix
        let over = p.coat(1...3, new: UUID())
        p.eachLook([over]) { $0.blend = .screen; $0.opacity = 0.5 }
        XCTAssertNil(p.looks([over])[0].blend)
        XCTAssertEqual(p.overlays.first { $0.id == over }?.blend, .normal)
        XCTAssertEqual(p.looks([over])[0].opacity, 0.5)
    }

    /// The first keyframe changes nothing. A change somewhere else makes the second one, and between them it moves.
    func testKeyframesOnEveryTrack() {
        for n in 0..<3 {
            var (p, _, b, up, text) = start()
            let (id, one, two) = [(b, 11.0, 15.0), (up, 13, 16), (text, 3, 5)][n]
            let key = UUID()
            p.addKey(id, at: one, key: key)
            XCTAssertEqual(p.keyMarks(id).map(\.id), [key], "\(n)")
            XCTAssertEqual(p.keyMarks(id)[0].at, one, accuracy: 0.001)
            XCTAssertEqual(p.looks([id], at: one)[0].opacity, 1)
            // once more at the same place: still one
            p.addKey(id, at: one + 0.01, key: UUID())
            XCTAssertEqual(p.keyMarks(id).count, 1)
            p.eachLook([id], at: two) { $0.opacity = 0; $0.transform.x = 0.4 }
            XCTAssertEqual(p.keyMarks(id).count, 2, "\(n)")
            XCTAssertEqual(p.keyMarks(id)[1].at, two, accuracy: 0.001)
            XCTAssertEqual(p.looks([id], at: one)[0].transform.x, 0, accuracy: 1e-9)
            XCTAssertEqual(p.looks([id], at: (one + two) / 2)[0].transform.x, 0.2, accuracy: 0.001)
            XCTAssertEqual(p.looks([id], at: two)[0].opacity, 0, accuracy: 1e-9)
            // a change at a keyframe changes that one
            p.eachLook([id], at: two) { $0.opacity = 0.6 }
            XCTAssertEqual(p.keyMarks(id).count, 2)
            XCTAssertEqual(p.looks([id], at: one)[0].opacity, 1, accuracy: 1e-9)
            p.easeKey(id, key, .linear, nil)
            XCTAssertEqual(p.looks([id], at: one + (two - one) / 4)[0].opacity, 0.9, accuracy: 0.001)
            // without a moment the whole movement moves
            p.eachLook([id]) { $0.transform.y += 0.1 }
            XCTAssertEqual(p.looks([id], at: two)[0].transform.y, 0.1, accuracy: 1e-9)
            XCTAssertEqual(p.looks([id], at: one)[0].transform.y, 0.1, accuracy: 1e-9)
            p.removeKey(id, p.keyMarks(id)[1].id)
            XCTAssertEqual(p.looks([id], at: two)[0].transform.x, 0, accuracy: 1e-9)
            p.removeKey(id, key)
            XCTAssertFalse(p.hasKeys(id))
            XCTAssertEqual(p.looks([id])[0].transform.y, 0.1, accuracy: 1e-9, "it stays as it was at the last one")
        }
    }

    func testCropMovesByKeyframesToo() {
        var (p, _, b, up, _) = start()
        for id in [b, up] {
            p.eachLook([id]) { $0.crop = { var c = CropRect(); c.left = 0.2; return c }() }
            p.addKey(id, at: 13, key: UUID())
            p.eachLook([id], at: 16) { $0.crop?.left = 0.4 }
            XCTAssertEqual(p.looks([id], at: 13)[0].crop?.left ?? 0, 0.2, accuracy: 0.001)
            XCTAssertEqual(p.looks([id], at: 14.5)[0].crop?.left ?? 0, 0.3, accuracy: 0.001)
            p.removeKeys(id, at: 16)
            XCTAssertFalse(p.hasKeys(id))
            XCTAssertEqual(p.looks([id])[0].crop?.left ?? 0, 0.4, accuracy: 0.001, "as it was under the playhead")
        }
    }

    func testTheBoxOfACrop() {
        var c = CropRect()
        (c.left, c.right, c.top, c.bottom) = (0.1, 0.2, 0.3, 0.1)
        let b = CropBox(c, aspect: 16.0 / 9)
        XCTAssertEqual([b.x0, b.x1, b.y0, b.y1].map { ($0 * 1000).rounded() }, [100, 800, 300, 900])
        var n = c
        b.put(&n)
        XCTAssertEqual([n.left, n.right, n.top, n.bottom].map { ($0 * 1000).rounded() }, [100, 200, 300, 100])
        // the left edge pulled, the others stay
        b.pulled(-1, 0, to: 0.25, 0.9, free: false).put(&n)
        XCTAssertEqual([n.left, n.right, n.top, n.bottom].map { ($0 * 1000).rounded() }, [250, 200, 300, 100])
        // moved: as large as it was, and never out of the picture
        let m = b.moved(0.5, 0, free: false)
        XCTAssertEqual(m.x1, 1, accuracy: 1e-9)
        XCTAssertEqual(m.x1 - m.x0, 0.7, accuracy: 1e-9)
        // seen in a mirror the left edge is on the right
        c.flipX = true
        XCTAssertEqual(CropBox(c, aspect: 16.0 / 9).x0, 0.2, accuracy: 1e-9)
    }

    /// Slip: another part of the footage in the same place, just as long. The captions go with their words.
    func testSlip() {
        var (p, a, b, up, _) = start()
        XCTAssertFalse(p.clipAnywhere(a)!.canSlip, "all of it plays")
        XCTAssertFalse(p.clipAnywhere(up)!.canSlip)
        XCTAssertTrue(p.clipAnywhere(b)!.canSlip)
        p.addKey(b, at: 12, key: UUID())
        p.captions = Captions(language: "cs", words: [], cues: [CaptionCue(start: 14, end: 15, text: "x", words: [])], style: CaptionStyle())
        let was = p, marks = p.keyMarks(b).map(\.at), tracks = p.captionTracks
        p.editClips([b]) { $0.slip(to: 8) }
        p.captionTracks = p.captions(tracks, since: was)
        let c = p.clipAnywhere(b)!
        XCTAssertEqual(c.inPoint, 8); XCTAssertEqual(c.outPoint, 28)
        XCTAssertEqual(p.clipStarts, was.clipStarts); XCTAssertEqual(p.duration, was.duration, accuracy: 1e-9)
        XCTAssertEqual(p.keyMarks(b)[0].at, marks[0], accuracy: 1e-6, "a keyframe stays where it is in the clip")
        XCTAssertEqual(p.captions?.cues.first?.start ?? 0, 12, accuracy: 0.01, "four seconds of footage at 2x")
        // no further than the footage goes
        p.editClips([b]) { $0.slip(to: 100) }
        XCTAssertEqual(p.clipAnywhere(b)!.outPoint, 40)
        p.editClips([b]) { $0.slip(to: -3) }
        XCTAssertEqual(p.clipAnywhere(b)!.inPoint, 0)
        // the same on a track above
        p.editClips([up]) { ($0.inPoint, $0.outPoint) = (0, 2) }
        p.editClips([up]) { $0.slip(to: 3) }
        XCTAssertEqual(p.clipAnywhere(up)!.inPoint, 3, accuracy: 1e-6)
        XCTAssertEqual(p.clipAnywhere(up)!.duration, 2, accuracy: 1e-6)
        XCTAssertEqual(p.overlays.first { $0.id == up }!.start, 12, accuracy: 1e-6)
    }

    /// The pivot goes elsewhere, the picture stays: every place of the footage is seen where it was.
    func testPivot() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.aspect = 1.5
        (c.transform.scale, c.transform.rotation, c.transform.stretchX, c.transform.x) = (1.3, 0.4, 1.2, 0.1)
        var p = Project(name: "x")
        p.clips = [c]
        let was = try XCTUnwrap(p.sight(c.id, at: 1)), t = p.pivoted(Looks(c), 0.3, -0.2)
        XCTAssertEqual(t.anchorX, 0.3)
        p.clips[0].transform = t
        let now = try XCTUnwrap(p.sight(c.id, at: 1))
        for x in [CGPoint(x: 0, y: 0), CGPoint(x: 0.9, y: 0.4)] {
            XCTAssertEqual(was.seen(x).x, now.seen(x).x, accuracy: 1e-6)
            XCTAssertEqual(was.seen(x).y, now.seen(x).y, accuracy: 1e-6)
        }
    }
    func testZoomTurned() {
        var z = AutoZoom()
        (z.start.zoom, z.end.zoom, z.end.x) = (1, 1.5, 0.2)
        let away = z.turned(closer: false)
        XCTAssertEqual(away.start.zoom, 1.5); XCTAssertEqual(away.start.x, 0.2); XCTAssertEqual(away.end.zoom, 1)
        XCTAssertEqual(away.turned(closer: false), away)
        z.end.zoom = 1
        XCTAssertGreaterThan(z.turned(closer: true).end.zoom, 1.1)
    }

    /// Everything of the placement comes through a change in the window, with keyframes and without.
    func testWholePlacement() throws {
        var p = Project(name: "x")
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.aspect = 1.5
        p.clips = [c]
        var o = Overlay.of(c, at: 1, canvas: p.canvas.aspect)
        o.id = UUID()
        p.overlays = [o]
        for id in [c.id, o.id] {
            p.eachLook([id]) { l in (l.transform.tiltX, l.transform.stretchX, l.transform.depth, l.transform.hideBack, l.transform.perspective) = (0.5, 1.4, -0.3, true, 0.2) }
            let t = try XCTUnwrap(p.looks([id]).first).transform
            XCTAssertEqual(t.tiltX, 0.5, accuracy: 1e-9); XCTAssertEqual(t.stretchX, 1.4, accuracy: 1e-9); XCTAssertEqual(t.depth, -0.3, accuracy: 1e-9)
            XCTAssertTrue(t.hideBack); XCTAssertEqual(t.perspective, 0.2, accuracy: 1e-9)
        }
    }
}
