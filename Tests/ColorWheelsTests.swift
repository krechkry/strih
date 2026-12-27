import CoreImage
import XCTest
@testable import Bombocut

/// Color wheels in numbers (iOS 1.6 16): each on its part of the brightness, the color without a brightness of its own.
final class WheelMathTests: XCTestCase {
    typealias RGB = WheelMath.RGB

    static func fx(_ set: (inout Effects) -> Void) -> Effects { var e = Effects(); set(&e); return e }
    private func gray(_ e: Effects, _ v: Double) -> RGB { WheelMath(e).value(RGB(repeating: v)) }
    private func luma(_ c: RGB) -> Double { (c * WheelMath.luma).sum() }

    func testEachWheelHasItsPart() {
        func moved(_ w: ColorWheel, _ v: Double) -> Double { gray(Self.fx { $0[w].light = 1 }, v).x - v }
        XCTAssertGreaterThan(moved(.shadows, 0.1), moved(.shadows, 0.5) * 3)
        XCTAssertEqual(moved(.shadows, 1), 0, accuracy: 1e-12)
        XCTAssertGreaterThan(moved(.highlights, 0.9), moved(.highlights, 0.5) * 3)
        XCTAssertEqual(moved(.highlights, 0), 0, accuracy: 1e-12)
        XCTAssertGreaterThan(moved(.midtones, 0.5), moved(.midtones, 0.15) * 3)
        XCTAssertGreaterThan(moved(.midtones, 0.5), moved(.midtones, 0.85) * 3)
        XCTAssertEqual(moved(.midtones, 0), 0, accuracy: 1e-12)
        XCTAssertEqual(moved(.midtones, 1), 0, accuracy: 1e-12)
        // the color goes to the same parts
        for w in ColorWheel.allCases {
            let e = Self.fx { $0[w] = $0[w].color(hue: 240, amount: 1) }
            let blue: [Double] = [0.05, 0.5, 0.95].map { v in let c = gray(e, v); return c.z - c.x }
            XCTAssertEqual(blue.firstIndex(of: blue.max()!), w.rawValue, "\(w)")
            XCTAssertGreaterThan(blue[w.rawValue], 0.1)
        }
    }

    /// The hue on the wheel is the hue in the picture, and a gray stays exactly as bright.
    func testTheColorIsOnlyAColor() {
        for hue in stride(from: 0.0, to: 360, by: 15) {
            for w in ColorWheel.allCases {
                let e = Self.fx { $0[w] = $0[w].color(hue: hue, amount: 1) }
                XCTAssertEqual(e[w].hue, hue, accuracy: 1e-9)
                for v in [0.0, 0.2, 0.46, 0.8, 1, 1.7] {
                    let c = gray(e, v)
                    XCTAssertEqual(luma(c), v, accuracy: 1e-12, "\(w) \(hue) \(v)")
                }
            }
        }
        let red = WheelMath.tint(1, 0), green = WheelMath.tint(cos(2 * .pi / 3), sin(2 * .pi / 3))
        XCTAssertEqual(red.y, red.z, accuracy: 1e-12); XCTAssertGreaterThan(red.x, 0)
        XCTAssertEqual(green.x, green.z, accuracy: 1e-12); XCTAssertGreaterThan(green.y, 0)
    }

    /// Every mix of the three brightnesses at the ends of their sliders still rises, without a step or a corner a sky would show.
    func testGradientsStaySmooth() {
        let n = 2000
        for a in [-1.0, 0, 1] { for b in [-1.0, 0, 1] { for c in [-1.0, 0, 1] {
            let e = Self.fx { $0[.shadows].light = a; $0[.midtones].light = b; $0[.highlights].light = c }
            let v: [Double] = (0...n).map { gray(e, Double($0) / Double(n) * 1.5).x }
            var slope = v[1] - v[0]
            for i in 1...n {
                let now: Double = v[i] - v[i - 1]
                XCTAssertGreaterThan(now, 0, "\(a) \(b) \(c) at \(i)")
                XCTAssertLessThan(now * Double(n) / 1.5, 2.2, "\(a) \(b) \(c) at \(i)")
                XCTAssertLessThan(abs(now - slope) * Double(n) / 1.5, 0.012, "\(a) \(b) \(c) at \(i)")
                slope = now
            }
        } } }
    }

    // MARK: The dot

    func testThePointOnTheWheel() {
        var p = WheelPoint(light: 0.4).color(3, 4)
        XCTAssertEqual(p.amount, 1, accuracy: 1e-12)
        XCTAssertEqual(p.light, 0.4)
        p = WheelPoint(light: 0.4).towards(240)
        XCTAssertEqual(p.hue, 240, accuracy: 1e-9)
        XCTAssertEqual(p.amount, 0.1, accuracy: 1e-9)
        XCTAssertEqual(p.name, "Blue")
        XCTAssertEqual(p.stronger(0.1).amount, 0.2, accuracy: 1e-9)
        XCTAssertEqual(p.stronger(-0.1), WheelPoint(light: 0.4), "back in the middle, the brightness stays")
        XCTAssertEqual(WheelPoint().stronger(0.1), WheelPoint())
        XCTAssertEqual(WheelPoint().color(hue: 350, amount: 0.5).name, "Red")
        XCTAssertEqual(p.towards(60), WheelPoint(light: 0.4), "the opposite color takes it back")
    }

    /// The dot follows the finger slower than it moves, wherever the finger came down.
    func testDragging() {
        var d = WheelDrag(from: WheelPoint(light: 0.3), finger: CGPoint(x: 90, y: 10))
        XCTAssertFalse(d.moved(to: CGPoint(x: 91, y: 10), reach: 50))
        XCTAssertEqual(d.point(WheelPoint(light: 0.3)), WheelPoint(light: 0.3), "still caught in the middle")
        XCTAssertFalse(d.moved(to: CGPoint(x: 140, y: 10), reach: 50))
        var p = d.point(WheelPoint(light: 0.3))
        XCTAssertEqual(p.amount, 0.45, accuracy: 1e-9)
        XCTAssertEqual(p.hue, 257, accuracy: 1e-6, "right is blue")
        XCTAssertEqual(p.light, 0.3)
        XCTAssertEqual(WheelDrag.shown(p).x, 0.45, accuracy: 1e-9)
        XCTAssertEqual(WheelDrag.shown(p).y, 0, accuracy: 1e-9)
        // far past the rim, and it comes back at once
        _ = d.moved(to: CGPoint(x: 900, y: 10), reach: 50)
        XCTAssertEqual(d.point(p).amount, 1, accuracy: 1e-9)
        _ = d.moved(to: CGPoint(x: 850, y: 10), reach: 50)
        XCTAssertEqual(d.point(p).amount, 0.55, accuracy: 1e-9)
        // back to the middle: it catches once
        XCTAssertTrue(d.moved(to: CGPoint(x: 790, y: 10), reach: 50))
        XCTAssertFalse(d.moved(to: CGPoint(x: 789, y: 10), reach: 50))
        XCTAssertEqual(d.point(p), WheelPoint(light: 0.3))
        // from where the dot is: a small move of a set color is a small move. Up is red
        d = WheelDrag(from: p, finger: .zero)
        _ = d.moved(to: CGPoint(x: 0, y: -10), reach: 50)
        p = d.point(p)
        XCTAssertEqual(WheelDrag.shown(p).x, 0.45, accuracy: 1e-9)
        XCTAssertEqual(WheelDrag.shown(p).y, 0.09, accuracy: 1e-9)
        d = WheelDrag(from: WheelPoint(), finger: .zero)
        _ = d.moved(to: CGPoint(x: 0, y: -60), reach: 50)
        XCTAssertEqual(d.point(WheelPoint()).name, "Red")
    }

    // MARK: The file

    private func tree<T: Encodable>(_ v: T) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(v)) }

    func testTheFile() throws {
        XCTAssertFalse(Effects().hasWheels)
        XCTAssertFalse(Effects().hasColor)
        XCTAssertNil(try tree(Effects())["wheels"], "an older project is saved as it was")
        let old = try JSONDecoder().decode(Effects.self, from: Data(#"{"exposure":0.3,"hslSat":[0,0,0.5,0,0,0,0,0]}"#.utf8))
        XCTAssertFalse(old.hasWheels)
        XCTAssertNil(try tree(old)["wheels"])
        let set = Self.fx { $0[.midtones] = WheelPoint(x: 0.25, y: -0.5, light: 0.125) }
        XCTAssertTrue(set.hasColor)
        guard case .array(let nine)? = try tree(set)["wheels"] else { return XCTFail("nine numbers") }
        XCTAssertEqual(nine.count, 9)
        XCTAssertEqual(try ProjectCoder.decode(Effects.self, from: ProjectCoder.encode(set)), set)

        var p = Project(name: "Wheels")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5)]
        p.overlays = [Overlay(kind: .adjustment, start: 0, duration: 2)]
        func needs(_ change: (inout Project) -> Void) -> [String] { var q = p; change(&q); return ProjectFormat.needed(by: q).needs }
        XCTAssertEqual(needs { _ in }, [])
        XCTAssertEqual(needs { $0.clips[0].effects = set }, ["adjust.wheels"])
        XCTAssertEqual(needs { $0.overlays[0].effects = set }, ["adjust.wheels"])
        XCTAssertEqual(needs { $0.clips[0].keyframes = [Keyframe(t: 1, .adjust(AdjustLook(effects: set)))] }, ["adjust.wheels"])
        let own = MyFilter(id: "my:1", name: "Mine", effects: set, sliders: [])
        XCTAssertEqual(needs { $0.clips[0].filter = LookFilter(id: own.id, own: own) }, ["adjust.wheels"])
        p.clips[0].effects = set
        p.clips[0].filter = LookFilter(id: own.id, own: own)
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back, p)
        XCTAssertFalse(back.isSealed)
    }

    func testBetweenKeyframes() throws {
        let set = Self.fx { $0[.shadows] = WheelPoint(x: 0.6, y: -0.2, light: 0.4) }
        var c = Clip(mediaFile: "a.mov", sourceDuration: 5)
        c.keyframes = [Keyframe(t: 1, .adjust(AdjustLook()), ease: .linear), Keyframe(t: 3, .adjust(AdjustLook(effects: set)), ease: .linear),
                       Keyframe(t: 2, .move(ClipTransform(x: 0.2)))]
        c.keyframes.sortByTime()
        let half = c.look(atSource: 2).effects[.shadows]
        XCTAssertEqual(half.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(half.y, -0.1, accuracy: 1e-9)
        XCTAssertEqual(half.light, 0.2, accuracy: 1e-9)
        XCTAssertFalse(c.look(atSource: 1).effects.hasWheels)
        // Adjust's keyframes stay its own through a save
        let back = try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(c))
        XCTAssertEqual(back.keyframes, c.keyframes)
    }
}

/// What is drawn: the same numbers, in the right order, on every kind of picture.
final class WheelDrawingTests: XCTestCase {
    typealias RGB = WheelMath.RGB
    private static let srgb = CGColorSpace(name: CGColorSpace.extendedSRGB)!
    private static let hlg = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
    private static let looks: [(String, Effects)] = {
        var all: [(String, Effects)] = []
        for w in ColorWheel.allCases {
            for hue in [0.0, 100, 215, 300] { all.append(("\(w) \(hue)", WheelMathTests.fx { $0[w] = $0[w].color(hue: hue, amount: 1) })) }
            for light in [-1.0, 1] { all.append(("\(w) light \(light)", WheelMathTests.fx { $0[w].light = light })) }
        }
        all.append(("teal and orange", WheelMathTests.fx {
            $0[.shadows] = $0[.shadows].color(hue: 195, amount: 0.7)
            $0[.midtones] = WheelPoint(light: 0.2).color(hue: 30, amount: 0.3)
            $0[.highlights] = WheelPoint(light: -0.3).color(hue: 35, amount: 0.8)
        }))
        return all
    }()

    private func render(_ img: CIImage, _ n: Int, working: CGColorSpace, out: CGColorSpace = srgb) -> [RGB] {
        let ctx = CIContext(options: [.workingColorSpace: working, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false])
        var px = [Float](repeating: 0, count: n * 4)
        ctx.render(img, toBitmap: &px, rowBytes: n * 16, bounds: CGRect(x: 0, y: 0, width: n, height: 1), format: .RGBAf, colorSpace: out)
        return (0..<n).map { RGB(Double(px[$0 * 4]), Double(px[$0 * 4 + 1]), Double(px[$0 * 4 + 2])) }
    }

    private func image(_ px: [RGB], alpha: Double = 1, _ space: CGColorSpace = srgb) -> CIImage {
        let f: [Float] = px.flatMap { [Float($0.x * alpha), Float($0.y * alpha), Float($0.z * alpha), Float(alpha)] }
        return CIImage(bitmapData: f.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: px.count * 16,
                       size: CGSize(width: px.count, height: 1), format: .RGBAf, colorSpace: space)
    }

    private let colors: [RGB] = (0...20).map { RGB(repeating: Double($0) / 20) } + [[0.8, 0.6, 0.5], [0.15, 0.7, 0.3], [0.1, 0.2, 0.7], [0.9, 0.3, 0.2]]

    /// In the preview and an SDR export (Rec. 709) and in an HDR export (HLG), where light goes on above white.
    func testTheGPUCountsLikeWheelMath() {
        let video = CGColorSpace(name: CGColorSpace.itur_709)!
        for (name, e) in Self.looks {
            let m = WheelMath(e)
            for (space, px) in [(video, colors), (Self.hlg, colors + [RGB(repeating: 1.2), RGB(repeating: 1.5)])] {
                let got = render(EffectsRenderer.color(image(px), e), px.count, working: space)
                for (c, g) in zip(px, got) {
                    let want = m.value(c)
                    for k in 0..<3 where want.min() > 0 {
                        XCTAssertEqual(g[k], want[k], accuracy: 0.006, "\(name) \(c) channel \(k)")
                    }
                }
            }
        }
    }

    /// Nothing set: the very same picture, no step added.
    func testNeutralIsTheSamePicture() {
        let img = image(colors)
        XCTAssertTrue(EffectsRenderer.color(img, Effects()) === img)
        var e = Effects()
        e[.shadows] = WheelPoint(x: 0.5)
        e[.shadows] = WheelPoint()
        XCTAssertTrue(EffectsRenderer.color(img, e) === img)
        XCTAssertEqual(e, Effects())
    }

    /// Curves, then HSL, then the wheels.
    func testTheOrder() {
        var curves = Effects(), hsl = Effects(), wheels = Effects()
        curves.curve = [0, 0.1, 0.5, 0.65, 1, 0.9]
        hsl.hslHue[0] = 1; hsl.hslSat[5] = -0.8; hsl.hslLum[3] = 0.7
        wheels[.shadows] = WheelPoint(light: 0.6).color(hue: 210, amount: 0.9)
        wheels[.highlights] = wheels[.highlights].color(hue: 40, amount: 0.9)
        var all = curves
        all.hslHue = hsl.hslHue; all.hslSat = hsl.hslSat; all.hslLum = hsl.hslLum; all.wheels = wheels.wheels
        let video = CGColorSpace(name: CGColorSpace.itur_709)!, img = image(colors)
        func draw(_ steps: [Effects]) -> [RGB] { render(steps.reduce(img) { EffectsRenderer.color($0, $1) }, colors.count, working: video) }
        func off(_ a: [RGB], _ b: [RGB]) -> Double { zip(a, b).map { x, y in max(abs(x.x - y.x), abs(x.y - y.y), abs(x.z - y.z)) }.max()! }
        let got = draw([all])
        XCTAssertLessThan(off(got, draw([curves, hsl, wheels])), 0.002)
        XCTAssertGreaterThan(off(got, draw([wheels, curves, hsl])), 0.03)
        XCTAssertGreaterThan(off(got, draw([curves, wheels, hsl])), 0.03)
    }

    /// LOG footage: on the finished colors, after the filter that converts it and after HSL. Also next to Adjust from before
    /// 1.6. A picture that stays in the log keeps what is over the top.
    func testLogFootage() {
        let img = LogGradeTests.image(LogGradeTests.colors), n = LogGradeTests.colors.count
        for (curve, id) in [(LogCurve.sLog3, "sLog3Neutral"), (.appleLog, "logNeutral")] {
            let f = LookFilter(id: id)
            for (name, w) in Self.looks {
                var e = w, rest = Effects()
                e.exposure = 0.3; e.hslSat[0] = 0.7
                (rest.exposure, rest.hslSat) = (e.exposure, e.hslSat)
                for math in [1, Effects.newestMath] {
                    (e.math, rest.math) = (math, math)
                    let want = LogGradeTests.numbers(EffectsRenderer.color(LogGrade.apply(img, rest, f, log: curve), w), n)
                    XCTAssertEqual(LogGradeTests.numbers(LogGrade.apply(img, e, f, log: curve), n), want, "\(curve) \(name) \(math)")
                }
            }
        }
        var e = Effects()
        e.exposure = 1
        e[.highlights] = WheelPoint(light: 0.5)
        let v = LogGradeTests.numbers(LogGrade.apply(LogGradeTests.image([[0.9, 0.9, 0.9], [0.95, 0.95, 0.95]]), e, nil, log: .sLog3), 2)
        XCTAssertGreaterThan(v[0].x, 1)
        XCTAssertGreaterThan(v[1].x, v[0].x + 0.02)
    }

    /// A see-through layer: the same colors, the same alpha, and nothing where there is nothing.
    func testSeeThrough() {
        let e = Self.looks.last!.1, video = CGColorSpace(name: CGColorSpace.itur_709)!
        func alpha(_ a: Double) -> [Float] {
            let ctx = CIContext(options: [.workingColorSpace: video, .workingFormat: CIFormat.RGBAh])
            var px = [Float](repeating: 0, count: 4)
            ctx.render(EffectsRenderer.color(image([[0.8, 0.6, 0.5]], alpha: a), e), toBitmap: &px, rowBytes: 16,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: Self.srgb)
            return px
        }
        let whole = alpha(1), half = alpha(0.5)
        XCTAssertEqual(half[3], 0.5, accuracy: 0.002)
        for k in 0..<3 { XCTAssertEqual(half[k] / half[3], whole[k], accuracy: 0.01) }
        XCTAssertEqual(alpha(0), [0, 0, 0, 0])
    }

    /// In a saved look the strength mixes them in like everything else.
    func testInASavedFilter() {
        let e = Self.looks.last!.1, img = image(colors), video = CGColorSpace(name: CGColorSpace.itur_709)!
        let own = MyFilter(id: "my:w", name: "W", effects: e, sliders: [])
        func draw(_ k: Double) -> [RGB] { render(FilterRenderer.apply(img, LookFilter(id: own.id, strength: k, own: own)), colors.count, working: video, out: video) }
        let none = draw(0), half = draw(0.5), full = draw(1)
        XCTAssertEqual(full, render(EffectsRenderer.color(img, e), colors.count, working: video, out: video))
        for i in colors.indices { for k in 0..<3 { XCTAssertEqual(half[i][k], (none[i][k] + full[i][k]) / 2, accuracy: 0.003) } }
    }
}

/// In the editor: everything that carries Adjust carries the wheels.
@MainActor
final class WheelEditingTests: XCTestCase {
    private var model: EditorModel!

    override func setUp() async throws {
        var p = Project(name: "Wheels")
        p.clips = (0..<3).map { Clip(mediaFile: "w\($0).mov", sourceDuration: 5) }
        p.overlays = [Overlay(kind: .adjustment, start: 0, duration: 4)]
        model = EditorModel(project: p, store: ProjectStore(persist: false))
        model.selectedClipID = p.clips[0].id
    }

    override func tearDown() async throws { model.tearDown(); model = nil }

    private func drag(_ w: ColorWheel, to x: Double, light: Double = 0) {
        model.lookEditBegan()
        for k in 1...8 { model.editLook { $0.effects[w] = WheelPoint(x: x * Double(k) / 8, light: light * Double(k) / 8) } }
        model.lookEditEnded()
    }

    func testOneDragIsOneUndo() {
        drag(.shadows, to: 0.5, light: 0.2)
        drag(.highlights, to: -0.4)
        XCTAssertEqual(model.project.clips[0].effects[.shadows], WheelPoint(x: 0.5, light: 0.2))
        XCTAssertTrue(model.hasAnyEffects)
        model.undo()
        XCTAssertEqual(model.project.clips[0].effects[.shadows], WheelPoint(x: 0.5, light: 0.2))
        XCTAssertTrue(model.project.clips[0].effects[.highlights].isNeutral)
        model.setWheel(.shadows) { $0 = WheelPoint() }
        XCTAssertFalse(model.project.clips[0].effects.hasWheels)
        model.undo()
        XCTAssertEqual(model.project.clips[0].effects[.shadows].x, 0.5)
        model.undo()
        XCTAssertFalse(model.project.clips[0].effects.hasWheels)
    }

    func testResets() {
        drag(.midtones, to: 0.5)
        model.resetLookTab(.basic)
        XCTAssertTrue(model.project.clips[0].effects.hasWheels, "another tab")
        model.resetLookTab(.advanced)
        XCTAssertEqual(model.project.clips[0].effects, Effects())
        model.undo()
        XCTAssertTrue(model.project.clips[0].effects.hasWheels)
        model.resetLookTabs([.basic, .advanced, .effects])
        XCTAssertEqual(model.project.clips[0].effects, Effects())
    }

    func testKeyframesGroupsLayersAndApplyTo() {
        // on a keyframe
        model.project.clips[0].keyframes = [Keyframe(t: 0, .adjust(AdjustLook())), Keyframe(t: 4, .adjust(AdjustLook()))]
        model.currentTime = 4
        drag(.shadows, to: 0.8)
        XCTAssertFalse(model.project.clips[0].look(atSource: 0).effects.hasWheels)
        XCTAssertEqual(model.project.clips[0].look(atSource: 4).effects[.shadows].x, 0.8, accuracy: 1e-9)
        XCTAssertGreaterThan(model.project.clips[0].look(atSource: 2).effects[.shadows].x, 0.1)
        model.project.clips[0].keyframes = []
        // to the other clips
        drag(.shadows, to: 0.3)
        _ = model.applyToAll(.adjust)
        XCTAssertTrue(model.project.clips.allSatisfy { $0.effects[.shadows].x == 0.3 })
        // an adjustment layer
        model.selectOverlay(model.project.overlays[0].id)
        drag(.highlights, to: 0.6)
        XCTAssertEqual(model.project.overlays[0].effects[.highlights].x, 0.6)
        // a group
        let ids = model.project.clips.prefix(2).map(\.id)
        var s = ClipStack(clipIDs: ids)
        s.effects[.midtones] = WheelPoint(light: 0.5)
        XCTAssertTrue(s.hasLayer)
    }

    func testSaveAsFilter() throws {
        drag(.midtones, to: 0.4, light: 0.1)
        let was = MyFilterStore.load()
        defer { MyFilterStore.save(was) }
        let f = try XCTUnwrap(model.saveLookAsFilter(name: "Wheels", sliders: []))
        XCTAssertEqual(f.effects[.midtones], WheelPoint(x: 0.4, light: 0.1))
        XCTAssertEqual(MyFilterStore.filter(f.id)?.effects, f.effects)
    }

    func testBomboFindsThem() {
        for q in ["color wheels", "barevná kolečka", "grading", "lift gamma gain", "kolečka", "primaries"] {
            XCTAssertEqual(HelperKnowledge.search(q).first?.id, "tool.Adjust", q)
            XCTAssertEqual(HelperGuides.search(q).first?.id, "look", q)
        }
    }
}
