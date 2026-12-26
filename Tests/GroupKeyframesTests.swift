import XCTest
@testable import Bombocut

/// Keyframes by function (iOS 1.6 11): Transform, Adjust and Crop have keyframes of their own. Old projects, whose
/// keyframes are about everything at once, look the same, and older versions still open the new ones.
@MainActor
final class GroupKeyframesTests: XCTestCase {
    // MARK: Old projects look the same

    /// How versions up to 1.5.2 read their keyframes, word for word.
    private struct Old {
        var look: Look, crop: CropRect?, keys: [SharedKeyframe]

        private func blend<V>(_ s: Double, _ value: (SharedKeyframe) -> V, _ lerp: (V, V, Double) -> V) -> V {
            let first = keys[0], last = keys[keys.count - 1]
            if keys.count == 1 || s <= first.t { return value(first) }
            if s >= last.t { return value(last) }
            var i = 0
            while i < keys.count - 2 && s > keys[i + 1].t { i += 1 }
            let a = keys[i], b = keys[i + 1]
            let f = min(max((s - a.t) / max(b.t - a.t, 1e-9), 0), 1)
            return lerp(value(a), value(b), a.ease.apply(f, a.easeDir ?? .both))
        }

        func look(at s: Double) -> Look { keys.isEmpty ? look : blend(s, \.look, Look.lerp) }

        func crop(at s: Double) -> CropRect? {
            guard keys.contains(where: { $0.crop != nil }) else { return crop }
            let out = blend(s, { $0.crop ?? crop ?? CropRect() }, CropRect.lerp)
            return out == CropRect() ? nil : out
        }
    }

    private struct Dice: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return s ^ (s >> 29) }
    }

    /// Shared keyframes the way old versions made them, some of them about nothing in particular.
    private func old(_ d: inout Dice) -> Old {
        func r(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b, using: &d) }
        func yes() -> Bool { Bool.random(using: &d) }
        func transform() -> ClipTransform {
            var t = ClipTransform(x: r(-1, 1), y: r(-1, 1), scale: r(0.1, 3), rotation: r(-3, 3))
            if yes() { t.stretchX = r(0.5, 2); t.anchorY = r(-0.5, 0.5); t.tiltX = r(-1, 1); t.hideBack = yes() }
            return t
        }
        func effects(_ math: Int) -> Effects {
            var e = Effects()
            e.exposure = r(-1, 1)
            e.math = math
            if yes() { e.saturation = r(-1, 1); e.curve = [0, r(0, 0.3), 1, 1]; e.grain = r(0, 1) }
            return e
        }
        func crop() -> CropRect {
            var c = CropRect()
            switch Int.random(in: 0...3, using: &d) {
            case 0: c.left = r(0, 0.4); c.radius = r(0, 1)
            case 1: c.kind = .ellipse; c.ellipse = CropEllipse(cx: r(0, 1), cy: 0.5, rx: r(0.1, 0.5), ry: 0.2); c.feather = r(0, 1)
            case 2: c.kind = .curve; c.points = (0..<Int.random(in: 1...5, using: &d)).map { _ in CropPoint(x: r(0, 1), y: r(0, 1)) }
            default: c.flipX = true
            }
            return c
        }
        let math = yes() ? 1 : 2
        var o = Old(look: Look(transform: transform(), opacity: r(0, 1), effects: effects(math)), crop: yes() ? crop() : nil, keys: [])
        let moves = yes(), colors = yes(), fades = yes(), crops = Int.random(in: 0...2, using: &d)
        let still = Look(transform: transform(), opacity: r(0, 1), effects: effects(math)), one = crop()
        var t = r(-1, 1)
        for _ in 0..<Int.random(in: 1...6, using: &d) {
            var l = still
            if moves { l.transform = transform() }
            if colors { l.effects = effects(math) }
            if fades { l.opacity = r(0, 1) }
            var k = SharedKeyframe(t: t, look: l, ease: Ease.allCases.randomElement(using: &d)!, easeDir: yes() ? EaseDir.allCases.randomElement(using: &d) : nil)
            k.crop = crops == 0 ? nil : crops == 1 ? one : yes() ? crop() : nil
            o.keys.append(k)
            t += r(0.05, 3)
        }
        return o
    }

    private func near(_ a: Look, _ ac: CropRect?, _ b: Look, _ bc: CropRect?) -> Bool {
        SharedKeyframe(t: 0, look: a, crop: ac).isClose(to: SharedKeyframe(t: 0, look: b, crop: bc), nil) && (ac == nil) == (bc == nil)
            && a.effects.countsOldWay == b.effects.countsOldWay
    }

    /// 300 old clips and Stacks: at every moment the same look and crop as the old version drew, read from the file and
    /// after another save. A group whose value never changes has no keyframes.
    func testOldProjectsLookTheSame() throws {
        var d = Dice(s: 11)
        for n in 0..<300 {
            let o = old(&d)
            var c = Clip(mediaFile: "a.mov", sourceDuration: 20)
            (c.staticLook, c.crop) = (o.look, o.crop)
            // the file as 1.5.2 wrote it: the shared keyframes only
            var raw = try object(c)
            raw["keyframes"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(o.keys))
            let clip = try JSONDecoder().decode(Clip.self, from: JSONSerialization.data(withJSONObject: raw))
            let again = try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(clip))
            XCTAssertEqual(again, clip, "\(n): another save changed it")
            var s = ClipStack(clipIDs: [])
            (s.look, s.crop) = (o.look, o.crop)
            var rawStack = try object(s)
            rawStack["keyframes"] = raw["keyframes"]
            let stack = try JSONDecoder().decode(ClipStack.self, from: JSONSerialization.data(withJSONObject: rawStack))
            for k in 0...60 {
                let t = -2 + Double(k) * 0.35
                // (the old version counted the whole clip one way, too)
                XCTAssertTrue(near(clip.look(atSource: t), clip.crop(atSource: t), o.look(at: t), o.crop(at: t)), "clip \(n) at \(t)")
                XCTAssertTrue(near(stack.look(at: t), stack.crop(at: t), o.look(at: t), o.crop(at: t)), "Stack \(n) at \(t)")
            }
            for g in KeyGroup.allCases where clip.keyframes.has(g) && !(g == .move && KeyGroup.allCases.filter(clip.keyframes.has) == [.move]) {
                XCTAssertGreaterThan(Set(clip.keyframes.of(g).map(\.value)).count, 1, "\(n): \(g) never changes")
            }
            // what the older version gets back is what it gave
            let back = clip.sharedKeyframes
            XCTAssertEqual(back.map(\.t), o.keys.map(\.t), "\(n)")
            for (a, b) in zip(back, o.keys) { XCTAssertTrue(near(a.look, a.crop ?? clip.crop, b.look, b.crop ?? (o.keys.contains { $0.crop != nil } ? o.crop ?? CropRect() : o.crop)) || a.crop == nil, "\(n)"); XCTAssertEqual(a.ease, b.ease) }
            XCTAssertNil(clip.ownKeyframes(back), "\(n): the file grew a second list for nothing")
        }
    }

    func testOldLayersLookTheSame() throws {
        var d = Dice(s: 12)
        for n in 0..<200 {
            var o = old(&d)
            for k in o.keys.indices { o.keys[k].t = abs(o.keys[k].t); o.keys[k].look.effects = Effects() }
            o.keys.sort { $0.t < $1.t }
            var l = Overlay(kind: .image(file: "p.png"), start: 3, duration: 15)
            (l.transform, l.opacity, l.effects, l.crop) = (o.look.transform, o.look.opacity, o.look.effects, o.crop)
            var raw = try object(l)
            raw["keys"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(o.keys.map(OverlayKey.init)))
            let layer = try JSONDecoder().decode(Overlay.self, from: JSONSerialization.data(withJSONObject: raw))
            XCTAssertEqual(layer.effects, l.effects)
            XCTAssertEqual(try ProjectCoder.decode(Overlay.self, from: ProjectCoder.encode(layer)), layer)
            for k in 0...50 {
                let t = Double(k) * 0.3
                let p = layer.pose(at: 3 + t), was = o.look(at: t)
                XCTAssertTrue(near(Look(transform: p.transform, opacity: p.opacity), layer.crop(at: 3 + t),
                                   Look(transform: was.transform, opacity: was.opacity), o.crop(at: t)), "layer \(n) at \(t)")
            }
        }
    }

    /// Paper that stays goes by the layer's fixed size: a layer whose keyframes are all another size keeps them.
    func testStillPaperKeepsItsSize() {
        var o = Overlay(kind: .image(file: "p.png"), start: 0, duration: 4)
        o.fxs = [ClipFX(kind: .paper, paper: PaperFX(kind: .dirty, amount: 1, hold: 0))]
        let small = ClipTransform(scale: 0.5)
        o.sharedKeyframes = [0, 2].map { SharedKeyframe(t: $0, look: Look(transform: small)) }
        if o.fxs[0].paperSettings.isStill {
            XCTAssertEqual(o.transform.scale, 1)
            XCTAssertEqual(o.keyframes.of(.move).count, 2)
        }
        XCTAssertEqual(o.pose(at: 1).transform.scale, 0.5)
    }

    // MARK: One function at a time

    private func editor(_ change: (inout Project) -> Void = { _ in }) -> EditorModel {
        var p = Project(name: "groups")
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.aspect = 16.0 / 9
        p.clips = [c, { var d = c; d.id = UUID(); return d }()]
        p.overlays = [Overlay(kind: .image(file: "p.png"), start: 0, duration: 8)]
        p.stacks = [ClipStack(clipIDs: p.clips.map(\.id))]
        p.normalizeOverlays()
        change(&p)
        return EditorModel(project: p, store: ProjectStore())
    }

    private enum What: CaseIterable { case clip, layer, stack }

    private func select(_ w: What, _ m: EditorModel) {
        switch w {
        case .clip: m.selectedClipID = m.project.clips[0].id
        case .layer: m.selectOverlay(m.project.overlays[0].id)
        case .stack: m.selectedStackID = m.project.stacks[0].id
        }
    }

    private func open(_ g: KeyGroup?, _ m: EditorModel) {
        m.transformTab = g == .crop ? .crop : .transform
        m.transformPanelOpen = g == .crop || g == .move
        m.opacityPanelOpen = g == .adjust
    }

    private func change(_ g: KeyGroup, _ m: EditorModel, _ v: Double) {
        switch g {
        case .move: m.setTransform { $0.x = v }
        case .adjust: m.lookEditBegan(); m.editLook { $0.opacity = v }; m.lookEditEnded()
        case .crop: m.liveEditBegan(); m.editCrop { $0.left = v }; m.liveEditEnded()
        }
    }

    /// What Krystof wrote on 2026-12-26: moves, then a mask with one keyframe. The mask has one, the move keeps its own.
    func testAPanelOnlyTouchesItsOwnKeyframes() {
        for w in What.allCases {
            let m = editor()
            defer { m.tearDown() }
            select(w, m)
            // no panel: Transform
            XCTAssertEqual(m.keyGroup, .move)
            m.scrub(to: 1); m.toggleAnyKeyframe()
            m.scrub(to: 3); change(.move, m, 0.3)
            m.setEasing(.bezier, .out)
            let moves = m.selectedKeyframes
            XCTAssertEqual(moves.map(\.group), [.move, .move], "\(w)")

            for (n, g) in [KeyGroup.crop, .adjust].enumerated() {
                open(g, m)
                XCTAssertEqual(m.keyGroup, g)
                m.scrub(to: 1)
                XCTAssertFalse(m.keyHere, "\(w) \(g): the move's keyframe isn't this one's")
                XCTAssertFalse(m.canStepKey(1))
                XCTAssertFalse(m.canEase)
                // without keyframes the value is for the whole time
                change(g, m, 0.2)
                XCTAssertEqual(m.selectedKeyframes.of(g).count, 0, "\(w) \(g)")
                m.scrub(to: 2); m.toggleAnyKeyframe()
                XCTAssertTrue(m.keyHere)
                XCTAssertEqual(m.selectedKeyframes.of(g).count, 1, "\(w) \(g)")
                m.scrub(to: 4); change(g, m, 0.4)
                XCTAssertEqual(m.selectedKeyframes.of(g).count, 2)
                XCTAssertTrue(m.canStepKey(-1))
                m.stepAnyKeyframe(-1)
                XCTAssertEqual(m.currentTime, 2, accuracy: 0.02)
                m.setEasing(.linear, .both, all: true)
                XCTAssertEqual(m.selectedKeyframes.of(g).map(\.ease), [.linear, .linear])
                XCTAssertEqual(m.selectedKeyframes.of(.move), moves, "\(w): \(g) changed the move's keyframes")
                XCTAssertEqual(m.selectedKeyframes.count, 4 + 2 * n)
                // Transform doesn't see them either
                open(nil, m)
                m.scrub(to: 2)
                XCTAssertFalse(m.keyHere)
            }

            // a drag at 2 s adds a placement keyframe and nothing else
            let others = m.selectedKeyframes.filter { $0.group != .move }
            change(.move, m, -0.5)
            XCTAssertEqual(m.selectedKeyframes.of(.move).count, 3, "\(w)")
            XCTAssertEqual(m.selectedKeyframes.filter { $0.group != .move }, others)
            // taking the crop's away one by one leaves the picture as on the last one
            open(.crop, m)
            m.scrub(to: 4); m.toggleAnyKeyframe()
            m.scrub(to: 2); m.toggleAnyKeyframe()
            XCTAssertFalse(m.selectedKeyframes.has(.crop))
            XCTAssertEqual(m.editedCrop?.left ?? -1, 0.2, accuracy: 1e-9, "\(w)")
            XCTAssertEqual(m.selectedKeyframes.of(.move).count, 3)
            XCTAssertEqual(m.selectedKeyframes.of(.adjust).count, 2)
            m.undo()
            XCTAssertEqual(m.selectedKeyframes.of(.crop).count, 1)
            m.redo()
            XCTAssertFalse(m.selectedKeyframes.has(.crop))
        }
    }

    /// Easing opened from a panel stays about that panel's keyframes. An adjustment layer without an area has only opacity.
    func testWhatTheDiamondIsAbout() {
        let m = editor { p in
            p.overlays.append(Overlay(kind: .adjustment, start: 0, duration: 5))
            p.normalizeOverlays()
        }
        defer { m.tearDown() }
        select(.clip, m)
        open(.crop, m)
        m.easingGroup = m.keyGroup
        open(nil, m)
        XCTAssertEqual(m.keyGroup, .crop)
        m.easingGroup = nil
        XCTAssertEqual(m.keyGroup, .move)
        m.selectOverlay(m.project.overlays.first { $0.isAdjustment }!.id)
        XCTAssertEqual(m.keyGroup, .adjust)
        m.scrub(to: 1)
        m.toggleAnyKeyframe()
        XCTAssertEqual(m.selectedKeyframes.map(\.group), [.adjust])
    }

    /// Mirror sits in the Transform panel: it turns the whole clip and makes no crop keyframe.
    func testMirrorAddsNoKeyframe() {
        for w in What.allCases {
            let m = editor()
            defer { m.tearDown() }
            select(w, m)
            open(.crop, m)
            m.scrub(to: 1); m.toggleAnyKeyframe()
            m.scrub(to: 3); change(.crop, m, 0.3)
            open(.move, m)
            m.scrub(to: 2)
            m.setMirror(x: true, y: false)
            XCTAssertEqual(m.selectedKeyframes.count, 2)
            for t in [0.5, 2, 5] { m.scrub(to: t); XCTAssertEqual(m.editedCrop?.flipX, true, "\(w) \(t)") }
            XCTAssertEqual(m.editedCrop?.left ?? 0, 0.3, accuracy: 1e-9)
        }
    }

    // MARK: Copy, Apply to, split, reverse, speed, GIF

    private var moving: [Keyframe] {
        [Keyframe(t: 1, .move(ClipTransform(x: 0.1)), ease: .linear), Keyframe(t: 2, .crop({ var c = CropRect(); c.left = 0.1; return c }())),
         Keyframe(t: 3, .adjust(AdjustLook(opacity: 0.4)), ease: .quad, easeDir: .in), Keyframe(t: 4, .move(ClipTransform(x: 0.9, scale: 2))),
         Keyframe(t: 5, .crop({ var c = CropRect(); c.left = 0.4; return c }())), Keyframe(t: 6, .adjust(AdjustLook(opacity: 1)))]
    }

    func testApplyToReplacesOnlyItsFunction() {
        let m = editor { p in
            p.clips[0].keyframes = [Keyframe(t: 2, .crop({ var c = CropRect(); c.top = 0.3; return c }())), Keyframe(t: 4, .crop(CropRect()))]
            p.clips[1].keyframes = self.moving
        }
        defer { m.tearDown() }
        select(.clip, m)
        m.scrub(to: 2)
        m.applyToAll(.crop)
        var c = m.project.clips[1]
        XCTAssertEqual(c.keyframes.of(.crop).map(\.t), [2, 4])
        XCTAssertEqual(c.crop(atSource: 2)?.top, 0.3)
        XCTAssertEqual(c.keyframes.of(.move), moving.of(.move).enumerated().map { var k = $1; k.id = c.keyframes.of(.move)[$0].id; return k })
        XCTAssertEqual(c.keyframes.of(.adjust).count, 2)
        m.applyToAll(.adjust)
        c = m.project.clips[1]
        XCTAssertFalse(c.keyframes.has(.adjust))
        XCTAssertEqual(c.opacity, 1)
        XCTAssertEqual(c.keyframes.of(.move).count, 2)
        m.applyToAll(.transform)
        c = m.project.clips[1]
        XCTAssertEqual(c.keyframes.map(\.group), [.crop, .crop])
    }

    /// Cut anywhere, every function shows at the cut what it showed, and one without keyframes gets none.
    func testHalvesKeepEveryFunction() throws {
        var o = Overlay(kind: .image(file: "p.png"), start: 2, duration: 8)
        o.keyframes = moving
        for cut in [3.5, 5, 7.2] {
            let (a, b) = try XCTUnwrap(EditorModel.overlayHalves(o, at: 2 + cut))
            for h in [a, b] {
                XCTAssertEqual(h.pose(at: 2 + cut).transform.x, o.pose(at: 2 + cut).transform.x, accuracy: 1e-9)
                XCTAssertEqual(h.pose(at: 2 + cut).opacity, o.pose(at: 2 + cut).opacity, accuracy: 1e-9)
                XCTAssertEqual(h.crop(at: 2 + cut)?.left ?? 0, o.crop(at: 2 + cut)?.left ?? 0, accuracy: 1e-9)
            }
            XCTAssertEqual(o.trimmed(head: cut, tail: 0)?.keyframes.map(\.t), b.keyframes.map(\.t))
            XCTAssertTrue(Set(a.keyframes.map(\.id)).isDisjoint(with: b.keyframes.map(\.id)))
        }
        o.keyframes.drop(.crop)
        let (a, b) = try XCTUnwrap(EditorModel.overlayHalves(o, at: 5))
        XCTAssertFalse(a.keyframes.has(.crop) || b.keyframes.has(.crop))
        var s = ClipStack(clipIDs: [])
        s.keyframes = moving
        let (x, y) = s.halves(at: 3.5, length: 8, firstIDs: [], secondIDs: [])
        XCTAssertEqual(x.look(at: 3.5).transform.x, s.look(at: 3.5).transform.x, accuracy: 1e-9)
        XCTAssertEqual(y.look(at: 0).opacity, s.look(at: 3.5).opacity, accuracy: 1e-9)
    }

    /// Backwards each function runs the same way back, with the easing of its own stretch.
    func testReversedKeepsEachStretch() {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.keyframes = moving
        let r = c.reversing(to: "r.mov", length: 10)
        XCTAssertEqual(r.keyframes.map(\.t), [4, 5, 6, 7, 8, 9])
        XCTAssertEqual(r.keyframes.of(.move)[0].ease, .linear)
        XCTAssertEqual(r.keyframes.of(.crop)[0].ease, .smooth)
        XCTAssertEqual(r.keyframes.of(.adjust)[0].ease, .quad)
        for t in stride(from: 0.0, through: 10, by: 0.5) {
            XCTAssertEqual(r.look(atSource: 10 - t).transform.x, c.look(atSource: t).transform.x, accuracy: 1e-9)
        }
        XCTAssertEqual(r.unreversed().keyframes.map(\.t), c.keyframes.map(\.t))
    }

    func testSpeedGifAndCopyAsLayer() throws {
        var o = Overlay(kind: .video(file: "v.mov", sourceDuration: 20, inPoint: 0), start: 0, duration: 8)
        o.aspect = 1
        o.keyframes = moving
        EditorModel.setSpeed(&o, 2, timeline: 100)
        XCTAssertEqual(o.keyframes.map(\.t), [0.5, 1, 1.5, 2, 2.5, 3])
        let gif = o.showing(.movie(file: "w.mov", length: 60, loop: 1, aspect: 3, pace: 1), id: "mine.w", canvasAspect: 1)
        XCTAssertEqual(gif.keyframes.map(\.group), o.keyframes.map(\.group))
        XCTAssertEqual(gif.crop(at: 1)?.left, 0.1)

        // a clip whose colors move: a layer has no keyframes for them, only the opacity's come along
        let m = editor { $0.clips[0].keyframes = [Keyframe(t: 0, .adjust(AdjustLook(effects: { var e = Effects(); e.exposure = 0.5; return e }()))),
                                                  Keyframe(t: 2, .adjust(AdjustLook())), Keyframe(t: 3, .crop(CropRect()))] }
        defer { m.tearDown() }
        select(.clip, m)
        m.copyClipAsOverlay()
        let copy = try XCTUnwrap(m.project.overlays.first { $0.kind.isVideo })
        XCTAssertEqual(copy.keyframes.map(\.group), [.crop])
        XCTAssertEqual(copy.effects.exposure, 0.5)
        XCTAssertEqual(copy.opacity, 1)
    }

    // MARK: The file, and older versions

    private func object<T: Encodable>(_ v: T) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: ProjectCoder.encode(v)) as! [String: Any]
    }

    /// What 1.5.2 and Android do with the file: they play the shared keyframes (a bit different is allowed only where
    /// two functions are eased differently), carry the others along, and hand everything back.
    func testOlderVersionsOpenItAndHandItBack() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.transform.y = 0.2
        c.keyframes = moving
        let file = try object(c)
        XCTAssertNotNil(file["groupKeys"])
        let shared = try JSONDecoder().decode([SharedKeyframe].self, from: JSONSerialization.data(withJSONObject: file["keyframes"]!))
        let old = Old(look: c.staticLook, crop: c.crop, keys: shared)
        for k in 0...100 {
            let t = Double(k) * 0.08
            XCTAssertEqual(old.look(at: t).transform.x, c.look(atSource: t).transform.x, accuracy: 0.03, "at \(t)")
            XCTAssertEqual(old.look(at: t).opacity, c.look(atSource: t).opacity, accuracy: 0.03, "at \(t)")
            XCTAssertEqual(old.crop(at: t)?.left ?? 0, c.crop(atSource: t)?.left ?? 0, accuracy: 0.03, "at \(t)")
        }
        // on every keyframe exactly
        for k in moving { XCTAssertEqual(old.look(at: k.t).transform.x, c.look(atSource: k.t).transform.x, accuracy: 1e-9) }

        // read back: exactly as it was
        XCTAssertEqual(try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(c)), c)
        // the other app wrote the numbers a hair differently
        var again = file
        var list = file["keyframes"] as! [[String: Any]]
        list[0]["t"] = (list[0]["t"] as! Double) + 1e-9
        again["keyframes"] = list
        XCTAssertEqual(try decode(again).keyframes, c.keyframes)

        // a keyframe deleted in the older version: that is what counts now, looking like it did there
        list.removeLast()
        again["keyframes"] = list
        let edited = try decode(again)
        let there = Old(look: c.staticLook, crop: c.crop, keys: Array(shared.dropLast()))
        for k in 0...40 {
            let t = Double(k) * 0.2
            XCTAssertTrue(near(edited.look(atSource: t), edited.crop(atSource: t), there.look(at: t), there.crop(at: t)), "at \(t)")
        }
        // all of them deleted there
        again["keyframes"] = [Any]()
        XCTAssertTrue(try decode(again).keyframes.isEmpty)
        // a list this version can't read: the shared one
        again = file
        again["groupKeys"] = "later"
        XCTAssertFalse(try decode(again).keyframes.isEmpty)
    }

    private func decode(_ o: [String: Any]) throws -> Clip {
        try ProjectCoder.decode(Clip.self, from: JSONSerialization.data(withJSONObject: o))
    }

    /// A project that doesn't use it has no second list, and nothing asks for a newer version.
    func testTheFileOnlyGrowsWhenNeeded() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        XCTAssertNil(try object(c)["groupKeys"])
        c.keyframes = moving.of(.move)
        XCTAssertNil(try object(c)["groupKeys"])
        c.keyframes = moving.of(.crop)
        XCTAssertNil(try object(c)["groupKeys"])
        // one keyframe on the crop alone can't be told from any other
        c.keyframes = [moving[1]]
        XCTAssertNotNil(try object(c)["groupKeys"])
        XCTAssertEqual(try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(c)), c)
        var p = Project(name: "k")
        c.keyframes = moving
        p.clips = [c]
        XCTAssertEqual(ProjectFormat.needed(by: p).format, 1)
        XCTAssertEqual(ProjectFormat.needed(by: p).needs, [])
    }

    /// Keyframes about something this version doesn't know (only x, from the Mac one day): the project opens to look at.
    func testALaterKindOfKeyframeSealsTheProject() throws {
        var p = Project(name: "later")
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.keyframes = moving
        p.clips = [c]
        XCTAssertFalse(try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p)).isSealed)
        var o = try object(p)
        var clips = o["clips"] as! [[String: Any]]
        clips[0]["groupKeys"] = (clips[0]["groupKeys"] as! [Any]) + [["of": "move.x", "t": 1, "value": 0.3] as [String: Any]]
        o["clips"] = clips
        let read = try ProjectCoder.decode(Project.self, from: JSONSerialization.data(withJSONObject: o))
        XCTAssertTrue(read.isSealed)
        XCTAssertTrue((try object(read)["clips"] as! [[String: Any]])[0]["groupKeys"] as! NSArray == clips[0]["groupKeys"] as! NSArray)
    }

    /// 1.7 wants to keep a curve of its own next to `ease`: it survives a save, a copy, a move in time and a split, and goes
    /// when the easing is changed here or the clip turns around.
    func testAFieldFromLaterStaysWithItsKeyframe() throws {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.keyframes = moving
        var o = try object(c)
        var list = o["groupKeys"] as! [[String: Any]]
        for k in list.indices { list[k]["curve"] = [0.2, 0.1, 0.7, Double(k)] }
        o["groupKeys"] = list
        let read = try decode(o)
        func curves(_ keys: [Keyframe]) -> [JSONValue?] { keys.map { $0.extra.keys["curve"] } }
        let was = curves(read.keyframes)
        XCTAssertEqual(was.compactMap { $0 }.count, 6)
        XCTAssertEqual(curves(try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(read)).keyframes), was)
        XCTAssertEqual(curves(read.keyframes.renewed), was)
        XCTAssertEqual(curves(read.keyframes.shifted(2)), was)
        let (a, b) = read.keyframes.halves(at: 3.5)
        XCTAssertEqual(curves(a + b).compactMap { $0 }.count, 6)
        XCTAssertTrue(curves(read.reversing(to: "r.mov", length: 10).keyframes).allSatisfy { $0 == nil })

        let m = editor { $0.clips[0].keyframes = read.keyframes }
        defer { m.tearDown() }
        select(.clip, m)
        m.scrub(to: 1)
        m.setEasing(.quad, .in)
        let now = m.project.clips[0].keyframes
        XCTAssertNil(now[0].extra.keys["curve"])
        XCTAssertEqual(Array(curves(now).dropFirst()), Array(was.dropFirst()))
    }

    /// Random keyframes of all three functions come back from the file as they were, and what older versions get is close.
    func testAnyMixComesBack() throws {
        var d = Dice(s: 13)
        var most = 0.0   // (the values go from 0 to 0.45)
        for n in 0..<200 {
            var c = Clip(mediaFile: "a.mov", sourceDuration: 20)
            for g in KeyGroup.allCases {
                for _ in 0..<Int.random(in: 0...4, using: &d) {
                    let v = Double.random(in: 0...0.45, using: &d)
                    var k: Keyframe
                    switch g {
                    case .move: k = Keyframe(t: 0, .move(ClipTransform(x: v)))
                    case .adjust: k = Keyframe(t: 0, .adjust(AdjustLook(opacity: v)))
                    case .crop: k = Keyframe(t: 0, .crop({ var c = CropRect(); c.left = v; return c }()))
                    }
                    k.t = (Double.random(in: 0...10, using: &d) * 30).rounded() / 30
                    k.ease = Ease.allCases.randomElement(using: &d)!
                    k.easeDir = [nil, .in, .out].randomElement(using: &d)!
                    c.keyframes.insert(k)
                }
            }
            XCTAssertEqual(try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(c)), c, "\(n)")
            let old = Old(look: c.staticLook, crop: c.crop, keys: c.sharedKeyframes)
            guard !old.keys.isEmpty else { continue }
            XCTAssertEqual(Set(old.keys.map(\.id)).count, old.keys.count, "\(n): ids")
            for k in 0...100 {
                let t = Double(k) * 0.1
                most = max(most, abs(old.look(at: t).transform.x - c.look(atSource: t).transform.x), abs(old.look(at: t).opacity - c.look(atSource: t).opacity))
            }
        }
        XCTAssertLessThan(most, 0.025)
    }

    // MARK: Timeline

    func testDiamondsAtTheSameMomentStandNextToEachOther() {
        let keys = [Keyframe(t: 1, .move(ClipTransform())), Keyframe(t: 1, .adjust(AdjustLook())), Keyframe(t: 1, .crop(CropRect())),
                    Keyframe(t: 3, .crop(CropRect()))]
        let marks = KeyMark.all(keys, editing: .crop, side: 8) { CGFloat($0.t) * 100 }
        XCTAssertEqual(marks.map(\.full), [false, false, true, true])
        XCTAssertEqual(marks.map(\.x), [108, 92, 100, 300])
        XCTAssertTrue(KeyMark.all([], editing: .move, side: 8) { _ in 0 }.isEmpty)
    }
}
