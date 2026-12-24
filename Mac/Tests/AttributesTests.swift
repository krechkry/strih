import XCTest
@testable import Bombocut

/// What one thing wears goes on others of any kind, each takes what it can.
final class AttributesTests: XCTestCase {
    private func start() -> (Project, [UUID], UUID) {
        let p = EditTests.doc().project
        return (p, p.clips.map(\.id), p.overlays[0].id)
    }
    private func pasted(_ p: Project, _ from: UUID, _ to: [UUID], _ some: Set<Attribute>? = nil, at t: Double = 0, moving: Bool = true, stretch: Bool = false) throws -> Project {
        var q = p
        let a = try XCTUnwrap(p.attributes(of: from, at: t))
        try q.dress(Set(to), in: a, some ?? a.own, moving: moving, stretch: stretch, close: true)
        return q
    }

    func testOnlyWhatIsChosen() throws {
        var (p, c, _) = start()
        p.clips[0].filter = LookFilter(id: "x")
        p.clips[0].opacity = 0.5
        p.clips[0].effects.exposure = 0.7
        p.clips[0].fadeIn = 1
        p.clips[0].transform.scale = 2
        let a = try XCTUnwrap(p.attributes(of: c[0], at: 0))
        XCTAssertEqual(a.own, [.filter, .composite, .colors, .fades, .transform])
        let q = try pasted(p, c[0], [c[1], c[2]], [.filter, .colors])
        for n in [1, 2] {
            XCTAssertEqual(q.clips[n].filter?.id, "x")
            XCTAssertEqual(q.clips[n].effects.exposure, 0.7)
            XCTAssertEqual([q.clips[n].opacity, q.clips[n].fadeIn, q.clips[n].transform.scale], [1, p.clips[n].fadeIn, 1])
        }
        XCTAssertEqual(q.clips[0], p.clips[0])
        XCTAssertTrue(try XCTUnwrap(p.attributes(of: c[1], at: 0)).own.isEmpty, "a plain clip has nothing of its own")
    }

    /// Clip, text, whole Stack, sound: each takes only what it knows.
    func testAnythingToAnything() throws {
        var (p, c, t) = start()
        let st = ClipStack(clipIDs: [c[1], c[2]])
        p.stacks = [st]
        let sound = p.audio[0].id
        p.clips[0].filter = LookFilter(id: "x")
        p.clips[0].autoZoom = AutoZoom()
        p.clips[0].volume = 0.3
        p.clips[0].motionBlurOn = true
        p.clips[0].opacity = 0.4
        p.clips[0].mask = SubjectMask()
        let q = try pasted(p, c[0], [t, st.id, sound])
        XCTAssertEqual(q.stacks[0].filter?.id, "x")
        XCTAssertEqual([q.stacks[0].volume, q.stacks[0].opacity], [0.3, 0.4])
        XCTAssertTrue(q.stacks[0].motionBlurOn)
        XCTAssertGreaterThan(q.clips[1].stackBlur, 0)
        XCTAssertNil(q.clips[1].filter, "not on the clips in it")
        XCTAssertNil(q.overlays[0].filter, "a text wears no filter")
        XCTAssertNil(q.overlays[0].mask)
        XCTAssertNotNil(q.overlays[0].autoZoom)
        XCTAssertEqual(q.overlays[0].opacity, 0.4)
        XCTAssertEqual(q.audio[0].volume, 0.3)
        // and from a Stack back on a clip
        let r = try pasted(q, st.id, [c[0]], [.composite, .filter])
        XCTAssertEqual(r.clips[0].opacity, 0.4)
        // letters only between texts, their place stays
        p.overlays[0].style.size = 0.2
        var o = Overlay(kind: .text("druhy"), start: 20, duration: 3)
        o.style.x = 0.3
        p.overlays.append(o)
        let u = try pasted(p, t, [o.id, c[0]], [.style])
        XCTAssertEqual(u.overlays[1].style.size, 0.2)
        XCTAssertEqual(u.overlays[1].style.x, 0.3)
        XCTAssertEqual(u.clips[0], p.clips[0])
    }

    /// A move by keyframes: at its pace, or over the whole length. What isn't chosen keeps its own.
    func testKeyframes() throws {
        var (p, c, t) = start()
        p.addKey(c[0], at: 0, key: UUID())
        p.addKey(c[0], at: 4, key: UUID())
        p.eachLook([c[0]], at: 4) { $0.transform.scale = 3; $0.opacity = 0.2 }
        for k in p.clips[0].keyframes.indices { p.clips[0].keyframes[k].ease = .linear }
        // (the second clip begins at 5 s of its footage)
        var q = try pasted(p, c[0], [c[1]], [.transform])
        XCTAssertEqual(q.keyMarks(c[1]).map(\.at), [10, 14])
        XCTAssertEqual(q.looks([c[1]], at: 12).first!.transform.scale, 3.squareRoot(), accuracy: 0.001)
        XCTAssertEqual(q.looks([c[1]], at: 14).first!.opacity, 1, accuracy: 0.001)
        XCTAssertTrue(Set(q.clips[1].keyframes.map(\.id)).isDisjoint(with: p.clips[0].keyframes.map(\.id)))
        // on a text of 3 s: as far as it gets, or all of it faster
        q = try pasted(p, c[0], [t], [.transform])
        XCTAssertEqual(q.looks([t], at: 14.99).first!.transform.scale, pow(3, 0.75), accuracy: 0.02)
        q = try pasted(p, c[0], [t], [.transform], stretch: true)
        XCTAssertEqual(q.keyMarks(t).last!.at, 12 + 1.2, accuracy: 0.001)
        // without them: as it was under the playhead
        q = try pasted(p, c[0], [c[1]], [.transform], at: 2, moving: false)
        XCTAssertFalse(q.hasKeys(c[1]))
        XCTAssertEqual(q.clips[1].transform.scale, 3.squareRoot(), accuracy: 0.001)
        // the target fades by itself and goes on fading
        p.addKey(c[1], at: 11, key: UUID())
        p.addKey(c[1], at: 19, key: UUID())
        p.eachLook([c[1]], at: 19) { $0.opacity = 0 }
        for k in p.clips[1].keyframes.indices { p.clips[1].keyframes[k].ease = .linear }
        q = try pasted(p, c[0], [c[1]], [.transform])
        XCTAssertEqual(q.looks([c[1]], at: 15).first!.opacity, 0.5, accuracy: 0.01)
        XCTAssertEqual(q.looks([c[1]], at: 12).first!.transform.scale, 3.squareRoot(), accuracy: 0.01)
    }

    /// What follows makes room for a slower clip, by the rule of any speed.
    func testSpeedAndTransition() throws {
        var (p, c, _) = start()
        p.clips[0].speed = 0.5
        var q = try pasted(p, c[0], [c[1]], [.speed])
        XCTAssertEqual(q.clips[1].duration, 20, accuracy: 0.001)
        XCTAssertEqual(q.duration, p.duration + 10, accuracy: 0.001)
        // a sound plays as fast too
        q = try pasted(p, c[0], [p.audio[0].id], [.speed])
        XCTAssertEqual(q.audio[0].speed, 0.5)
        // a move goes at its pace whatever the speed was
        var fast = p
        fast.clips[0].speed = 2
        fast.addKey(c[0], at: 0, key: UUID()); fast.addKey(c[0], at: 1, key: UUID())
        fast.eachLook([c[0]], at: 1) { $0.transform.scale = 2 }
        q = try pasted(fast, c[0], [c[2]], [.speed, .transform])
        let start = q.clipStart(c[2])!
        XCTAssertEqual(q.keyMarks(c[2]).map { $0.at - start }.last ?? 0, 1, accuracy: 0.001)
        try p.setCut(c[1], CutTransition())
        XCTAssertTrue(try XCTUnwrap(p.attributes(of: c[1], at: 0)).own.contains(.cut))
        q = try pasted(p, c[1], [c[2], c[0]], [.cut])
        XCTAssertNotNil(q.clips[2].cut)
        XCTAssertNil(q.clips[0].cut, "nothing comes before the first one")
    }

    /// Audio FX go to clips, sounds and all clips of a Stack; the cleaned voice of the target stays its own.
    func testSoundEffects() throws {
        var (p, c, _) = start()
        p.clips[0].audioFX = [AudioFXItem(.echo)]
        var clean = SpeechFX(); clean.denoise = 0.5
        p.clips[1].speech = clean
        XCTAssertEqual(try XCTUnwrap(p.attributes(of: c[0], at: 0)).own, [.audioFX])
        var q = try pasted(p, c[0], [c[1], p.audio[0].id])
        XCTAssertEqual(q.clips[1].audioFX, p.clips[0].audioFX)
        XCTAssertEqual(q.clips[1].speech, clean)
        XCTAssertEqual(q.audio[0].audioFX, p.clips[0].audioFX)
        let id = UUID()
        try p.stackUp([c[1], c[2]], id: id)
        q = try pasted(p, c[0], [id])
        XCTAssertEqual(q.clips.filter { $0.audioFX == p.clips[0].audioFX }.count, 3)
        XCTAssertEqual(q.attributes(of: id, at: 0)?.own.contains(.audioFX), true)
    }
}
