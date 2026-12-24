import XCTest
@testable import Bombocut

/// What the mouse takes hold of on the timeline: edges of transitions, keyframes, points of a speed curve, and what
/// plays inside a clip.
final class TrimsTests: XCTestCase {
    /// V1: a (0 to 10, 5 s of footage left behind it), b (10 to 16, 3 s before it, 1 behind), c (16 to 20, all of it).
    /// V2: up (12 to 18, 2 s before it, 2 behind). A text from 2 to 6. A sound from 1 to 5, played from its 3rd second.
    private func start() -> (Project, a: UUID, b: UUID, c: UUID, up: UUID, text: UUID, sound: UUID) {
        var p = Project(name: "x")
        var a = Clip(mediaFile: "a.mov", sourceDuration: 15), b = Clip(mediaFile: "b.mov", sourceDuration: 10), up = Clip(mediaFile: "up.mov", sourceDuration: 10)
        let c = Clip(mediaFile: "c.mov", sourceDuration: 4)
        a.outPoint = 10
        (b.inPoint, b.outPoint) = (3, 9)
        (up.inPoint, up.outPoint) = (2, 8)
        p.clips = [a, b, c]
        var l = p.picture
        l.lanes[2] = [.clip(up, at: 12)]
        p.lay(l)
        let t = Overlay(kind: .text("x"), start: 2, duration: 4)
        p.overlays.append(t)
        var s = AudioItem(file: "s.m4a", name: "s", sourceDuration: 9, start: 1, duration: 4)
        s.inPoint = 3
        p.audio = [s]
        return (p, a.id, b.id, c.id, up.id, t.id, s.id)
    }
    private func cut(_ d: Double, _ kind: MotionAnim = .fade) -> CutTransition { var c = CutTransition(); c.kind = kind; c.duration = d; return c }
    private func pull(_ p: Project, _ id: UUID) throws -> JoinPull { try XCTUnwrap(JoinPull(XCTUnwrap(p.joints.first { $0.id == id }))) }

    // MARK: Transitions

    func testTheBandIsAsLongAsTheTransition() throws {
        var (p, _, b, c, _, _, _) = start()
        try p.setCut(b, cut(1))
        let s = try XCTUnwrap(p.joints.first { $0.id == b }?.span)
        XCTAssertEqual(s.lowerBound, 9.5, accuracy: 1e-6); XCTAssertEqual(s.upperBound, 10.5, accuracy: 1e-6)
        // the second clip has nothing before the cut: all of it lies behind
        try p.setCut(c, cut(0.8))
        let t = try XCTUnwrap(p.joints.first { $0.id == c }?.span)
        XCTAssertEqual(t.lowerBound, 16, accuracy: 1e-6); XCTAssertEqual(t.upperBound, 16.8, accuracy: 1e-6)
        XCTAssertEqual(p.duration, 20, accuracy: 1e-6)
    }

    func testAnEdgeGoesWithTheMouse() throws {
        var (p, _, b, _, _, _, _) = start()
        try p.setCut(b, cut(0.6))
        let u = try pull(p, b)
        XCTAssertEqual(u.now, 0.6, accuracy: 1e-6)
        for leading in [true, false] {
            for out in [-0.2, 0.1, 0.4, 0.9] {
                let (d, stop) = u.pulled(leading: leading, out, frame: 0.04)
                XCTAssertNil(stop)
                try p.setCut(b, cut(d))
                let s = try XCTUnwrap(p.joints.first { $0.id == b }?.span), edge = leading ? 10 - s.lowerBound : s.upperBound - 10
                XCTAssertEqual(edge, 0.3 + out, accuracy: 0.021, "\(leading) \(out)")
                XCTAssertEqual(p.duration, 20, accuracy: 1e-6, "nothing moves")
            }
        }
        // no longer than three seconds, no shorter than a tenth
        XCTAssertEqual(u.pulled(leading: false, 9, frame: 0.04).length, 3, accuracy: 1e-6)
        XCTAssertEqual(u.pulled(leading: false, 9, frame: 0.04).stop, .most)
        XCTAssertEqual(u.pulled(leading: true, -5, frame: 0.04).length, 0.1, accuracy: 1e-6)
        XCTAssertNil(u.pulled(leading: true, -5, frame: 0.04).stop)
        // a smooth cut is short
        try p.setCut(b, cut(0.3, .smooth))
        XCTAssertEqual(try pull(p, b).most, 0.6, accuracy: 1e-6)
    }

    /// Where the footage ends the pulling ends too, and nothing on the timeline gets shorter.
    func testItStopsWhereTheFootageEnds() throws {
        var (p, _, b, c, _, _, _) = start()
        try p.setCut(c, cut(0.6))
        let u = try pull(p, c)
        // b has one second behind its end, c nothing before its start
        let (d, stop) = u.pulled(leading: false, 5, frame: 0.04)
        XCTAssertEqual(d, 1, accuracy: 0.001); XCTAssertEqual(stop, .footage)
        XCTAssertEqual(u.pulled(leading: true, 1, frame: 0.04).stop, .footage, "nothing before the start of the second one")
        try p.setCut(c, cut(d))
        XCTAssertEqual(p.duration, 20, accuracy: 0.001)
        // no footage at all: they overlap already, that is as long as it gets, shorter it can be
        p.editClips([b]) { ($0.inPoint, $0.outPoint) = (0, 10) }
        try p.setCut(c, cut(0.6))
        let v = try pull(p, c), was = p.duration
        XCTAssertEqual(v.most, 0.6, accuracy: 0.001); XCTAssertEqual(v.pulled(leading: false, 1, frame: 0.04).stop, .footage)
        try p.setCut(c, cut(v.pulled(leading: false, -0.2, frame: 0.04).length))
        XCTAssertGreaterThan(p.duration, was + 0.1)
        // a short clip gives less than half of itself
        p.editClips([b]) { ($0.inPoint, $0.outPoint) = (4, 5) }
        try p.setCut(b, cut(0.2))
        XCTAssertEqual(try pull(p, b).pulled(leading: false, 3, frame: 0.04).stop, .short)
    }

    func testTheSameSumsAsThePlayer() throws {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<400 {
            var a = Clip(mediaFile: "a.mov", sourceDuration: 8), b = Clip(mediaFile: "b.mov", sourceDuration: 8)
            for k in 0..<2 {
                let i = Double.random(in: 0...3, using: &g), o = Double.random(in: 3.3...8, using: &g), v = [0.5, 1, 2].randomElement(using: &g)!
                if k == 0 { (a.inPoint, a.outPoint, a.speed) = (i, o, v) } else { (b.inPoint, b.outPoint, b.speed) = (i, o, v) }
            }
            b.cut = cut(Double.random(in: 0.1...3, using: &g))
            var p = Project(name: "x")
            p.clips = [a, b]
            let u = try pull(p, b.id), s = Project.cutShape(b.cut, a, b), t = u.shape(b.cut!.duration)
            XCTAssertEqual(t.ahead, s.head, accuracy: 1e-9); XCTAssertEqual(t.behind, s.tail + s.shrink, accuracy: 1e-9); XCTAssertEqual(t.shrink, s.shrink, accuracy: 1e-9)
            let m = u.pulled(leading: Bool.random(using: &g), Double.random(in: -2...4, using: &g), frame: 1 / 30).length
            XCTAssertLessThanOrEqual(u.shape(m).shrink, s.shrink + 0.001, "never more of what is seen")
        }
    }

    // MARK: Keyframes

    func testKeyframesMoveInTime() throws {
        var (p, a, _, _, up, text, _) = start()
        for id in [a, up, text] {
            for (n, t) in [0.5, 1.5, 3].enumerated() { p.addKey(id, at: p.clipStart(id)! + t, key: .made(from: id.uuidString, String(n))) }
            let k = p.keyMarks(id).map(\.id), start = p.clipStart(id)!
            func at() -> [Double] { p.keyMarks(id).map { (($0.at - start) * 1000).rounded() / 1000 } }
            XCTAssertEqual(at(), [0.5, 1.5, 3])
            p.moveKeys([k[1]], by: 0.5)
            XCTAssertEqual(at(), [0.5, 2, 3]); XCTAssertEqual(p.keyMarks(id).map(\.id), k)
            // never over the next one or out of the clip
            p.moveKeys([k[1]], by: 5)
            XCTAssertEqual(at(), [0.5, 2.96, 3])
            p.moveKeys([k[1], k[2]], by: -9)
            XCTAssertEqual(at(), [0.5, 0.54, 0.58])
            p.moveKeys([k[0]], by: -9)
            XCTAssertEqual(at(), [0, 0.54, 0.58])
            p.moveKeys(Set(k), by: 90)
            let end = (p.clipAnywhere(id)?.duration ?? 4) - 0.58
            XCTAssertEqual(at()[0], end, accuracy: 0.002); XCTAssertEqual(at()[2], end + 0.58, accuracy: 0.002)
        }
        // of more clips together: by what all of them have room for
        let some = Set(p.keyMarks(a).map(\.id) + p.keyMarks(text).map(\.id)), was = p.keyMarks(text).map(\.at)
        XCTAssertEqual(p.keyRoom(some).upperBound, 0, accuracy: 0.002)
        p.moveKeys(some, by: -1)
        XCTAssertEqual(p.keyMarks(text).map(\.at)[0], was[0] - 1, accuracy: 1e-6)
        XCTAssertEqual(p.marks(of: some).count, 6)
        XCTAssertEqual(p.keyRoom([]), 0...0)
    }

    /// On a clip with a curve they go by the time that is seen, not by the time of the footage.
    func testAKeyframeOnACurve() throws {
        var (p, a, _, _, _, _, _) = start()
        p.editClips([a]) { $0.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.5, v: 4), SpeedPoint(t: 1, v: 0.5)] }
        let long = p.clipAnywhere(a)!.duration, key = UUID()
        p.addKey(a, at: long * 0.3, key: key)
        p.moveKeys([key], by: long * 0.4)
        XCTAssertEqual(p.keyMarks(a)[0].at, long * 0.7, accuracy: 0.01)
        XCTAssertEqual(p.clipAnywhere(a)!.duration, long, accuracy: 1e-6)
    }

    // MARK: Slip

    func testSlipFollowsTheMouse() throws {
        var (p, a, b, _, up, _, sound) = start()
        let was = p
        // to the right: what was before comes in
        p.slip([b], by: 1)
        XCTAssertEqual(p.clipAnywhere(b)!.inPoint, 2, accuracy: 1e-6)
        p.slip([b], by: -9)
        XCTAssertEqual(p.clipAnywhere(b)!.outPoint, 10, accuracy: 1e-6, "no further than the footage")
        XCTAssertEqual(p.clipStarts, was.clipStarts)
        // more of them by the same, as far as all of them can
        p = was
        XCTAssertEqual(p.slipRoom([b, up, sound]).upperBound, 2, accuracy: 1e-6)
        XCTAssertEqual(p.slipRoom([b, up, sound]).lowerBound, -1, accuracy: 1e-6)
        p.slip([b, up, sound], by: 5)
        XCTAssertEqual(p.clipAnywhere(b)!.inPoint, 1, accuracy: 1e-6); XCTAssertEqual(p.clipAnywhere(up)!.inPoint, 0, accuracy: 1e-6)
        XCTAssertEqual(p.audio[0].inPoint, 1, accuracy: 1e-6); XCTAssertEqual(p.audio[0].start, 1); XCTAssertEqual(p.audio[0].duration, 4)
        XCTAssertEqual(p.overlays.first { $0.id == up }!.start, 12, accuracy: 1e-6)
        // twice as fast: a second on the timeline is two of the footage
        p = was
        p.editClips([a]) { $0.speed = 2 }
        p.slip([a], by: -1)
        XCTAssertEqual(p.clipAnywhere(a)!.inPoint, 2, accuracy: 1e-6)
        XCTAssertTrue(p.canSlip([a, sound])); XCTAssertFalse(p.canSlip([p.clips[2].id]), "all of it plays")
    }

    /// The footage a transition plays over isn't taken from it, and a curve stays with the clip.
    func testSlipMovesNothingElse() throws {
        var (p, a, b, _, _, _, _) = start()
        try p.setCut(b, cut(1))
        XCTAssertEqual(p.slipRoom([b]).upperBound, 2.5, accuracy: 1e-6)
        XCTAssertEqual(p.slipRoom([a]).lowerBound, -4.5, accuracy: 1e-6)
        let was = p.clipStarts
        p.slip([b], by: 50)
        XCTAssertEqual(p.clipStarts, was)
        XCTAssertEqual(p.clipAnywhere(b)!.inPoint, 0.5, accuracy: 1e-6)
        try p.setCut(b, nil)
        p.editClips([a]) { $0.speedCurve = [SpeedPoint(t: 0, v: 1), SpeedPoint(t: 0.3, v: 3), SpeedPoint(t: 1, v: 0.5)]; $0.curveSticks = true }
        let c = p.clipAnywhere(a)!
        p.slip([a], by: -1)
        XCTAssertEqual(p.clipAnywhere(a)!.duration, c.duration, accuracy: 1e-6)
        XCTAssertGreaterThan(p.clipAnywhere(a)!.inPoint, 0.5)
        XCTAssertEqual(p.clipAnywhere(a)!.speedCurve, c.speedCurve)
    }

    // MARK: The speed curve

    func testTheCurveOnAClip() throws {
        XCTAssertEqual(Bend.y(1), 0.5, accuracy: 1e-9)
        for v in [0.1, 0.25, 0.5, 0.8, 1.5, 2, 4, 10] { XCTAssertEqual(Bend.v(Bend.y(v)), v, accuracy: 0.011); XCTAssertTrue((0.02...0.98).contains(Bend.y(v)), "\(v) is seen") }
        XCTAssertLessThan(Bend.y(2), Bend.y(1)); XCTAssertEqual(Bend.v(0.505), 1, "it catches on the normal speed")
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.speedCurve = [SpeedPoint(t: 0, v: 4), SpeedPoint(t: 0.5, v: 4), SpeedPoint(t: 0.6, v: 1), SpeedPoint(t: 1, v: 1)]
        // the first half goes four times faster, so on the timeline it takes much less than half of the clip
        let w = c.duration * 100, d = Bend.dots(c, c.retime, head: 0, px: 100, CGSize(width: w, height: 40))
        XCTAssertEqual(d.count, 4); XCTAssertLessThan(Double(d[1].x), w * 0.3)
        XCTAssertEqual(d[0].x, 15); XCTAssertEqual(Double(d[3].x), w - 15, accuracy: 0.01)
        // the first move says whether it is the speed or the place
        var up = BendPull(id: c.id, n: 1, points: c.speedCurve!, from: .zero, high: 40, along: 0.001)
        let q = up.points(at: CGPoint(x: 3, y: 10))
        XCTAssertLessThan(q[1].v, 4); XCTAssertEqual(q[1].t, 0.5)
        var along = BendPull(id: c.id, n: 1, points: c.speedCurve!, from: .zero, high: 40, along: 0.001)
        XCTAssertEqual(along.points(at: CGPoint(x: -100, y: 3))[1].t, 0.4, accuracy: 1e-9)
        XCTAssertEqual(along.points(at: CGPoint(x: 900, y: 90))[1].t, 0.58, accuracy: 1e-9, "before the next one"); XCTAssertEqual(along.points(at: CGPoint(x: 900, y: 90))[1].v, 4)
        // the ends stay at the ends
        var end = BendPull(id: c.id, n: 0, points: c.speedCurve!, from: .zero, high: 40, along: 0.001)
        XCTAssertEqual(end.points(at: CGPoint(x: 100, y: 0))[0], c.speedCurve![0])
        // with Shift the same way of the mouse is only a fifth, from where it already is
        var fine = BendPull(id: c.id, n: 1, points: c.speedCurve!, from: .zero, high: 40, along: 0.001)
        _ = fine.points(at: CGPoint(x: 0, y: 10))
        let much = fine.points(at: CGPoint(x: 0, y: 20), fine: true)[1].v
        var same = BendPull(id: c.id, n: 1, points: c.speedCurve!, from: .zero, high: 40, along: 0.001)
        XCTAssertEqual(Bend.even(much), same.points(at: CGPoint(x: 0, y: 12))[1].v, accuracy: 1e-9)
        XCTAssertEqual(Bend.even(2.06), 2); XCTAssertEqual(Bend.even(2.53), 2.5); XCTAssertEqual(Bend.even(0.62), 0.6, accuracy: 1e-9)
    }

    /// What a cut in the hand shows is what is there when it is let go.
    func testRolledTransition() throws {
        for lane in [1, 2] {
            var (p, a, b, _, up, _, _) = start()
            p.takeOut([up], close: false)
            if lane == 2 { p.carry([a, b], by: 0, up: 1) }
            try p.setCut(b, cut(1.2))
            let j = try XCTUnwrap(p.joints.first { $0.id == b }), room = p.cutRange(a, b)
            XCTAssertEqual(j.lane, lane)
            for d in [room.lowerBound, room.lowerBound / 2, -0.2, 0.2, room.upperBound / 2, room.upperBound] {
                var q = p
                q.moveCut(a, b, by: d)
                let real = try XCTUnwrap(q.joints.first { $0.id == b }?.span), shown = try XCTUnwrap(j.rolled(a, b, by: d).span)
                XCTAssertEqual(real.lowerBound, shown.lowerBound, accuracy: 0.002, "track \(lane), \(d)")
                XCTAssertEqual(real.upperBound, shown.upperBound, accuracy: 0.002, "track \(lane), \(d)")
            }
        }
    }

    /// The first and the last point of a curve stay on the line and never go past the ones next to them.
    func testPointsOnTheLine() {
        var c = start().0.clips[0]
        for t in [0.03, 0.25, 0.5] {
            c.speedCurve = [SpeedPoint(t: 0, v: 3), SpeedPoint(t: t, v: 0.5), SpeedPoint(t: 0.97, v: 1), SpeedPoint(t: 1, v: 4)]
            let rt = c.retime, px = 60.0, size = CGSize(width: rt.outDuration * px, height: 48)
            for e in [Bend.Ends(), Bend.Ends(start: 40, end: 30)] {
                let all = Bend.dots(c, rt, head: 0, px: px, size, ends: e)
                XCTAssertEqual(all.map(\.x), all.map(\.x).sorted())
                XCTAssertTrue(all.allSatisfy { $0.x >= 0 && $0.x <= size.width })
                for n in [0, 3] {
                    let at = Double(all[n].x) / px, line = Double(all[n].y) / 48
                    XCTAssertEqual(Bend.speed(c, rt, at: at), Bend.v(line), accuracy: 0.12)
                }
            }
        }
    }
}
