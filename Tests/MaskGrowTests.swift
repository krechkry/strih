import CoreImage
import UIKit
import XCTest
@testable import Bombocut

/// Shrink / grow of an ellipse and a drawn mask (iOS 1.6 13, MaskGrow). Krystof 2026-12-27: "Add a slider for the border
/// offset. The easing goes from the middle of the edge, but when I have an object picked exactly I want to push it out."
final class MaskGrowTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private let ctx = CIContext(options: [.workingColorSpace: NSNull()])
    /// The farthest the edge moves on this picture, a part of its side.
    private let reach = MaskGrow.reach

    private func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, hole: Bool? = nil) -> CropShape {
        var s = CropShape(points: [CropPoint(x: x0, y: y0), CropPoint(x: x1, y: y0), CropPoint(x: x1, y: y1), CropPoint(x: x0, y: y1)], closed: true)
        s.hole = hole
        return s
    }

    private func mask(_ shapes: [CropShape], grow: Double, feather: Double = 0, invert: Bool = false, choppy: Bool = true) -> CropRect {
        var c = CropRect()
        c.kind = .curve
        c.choppy = choppy
        c.shapes = shapes
        c.growth = grow
        c.feather = feather
        c.invert = invert
        return c
    }

    private func oval(_ rx: Double, _ ry: Double, grow: Double, feather: Double) -> CropRect {
        var c = CropRect()
        c.kind = .ellipse
        c.ellipse = CropEllipse(rx: rx, ry: ry)
        c.growth = grow
        c.feather = feather
        return c
    }

    private func pixels(_ c: CropRect) throws -> [UInt8] {
        let m = try XCTUnwrap(CropShapeMask.mask(c, size))
        var out = [UInt8](repeating: 0, count: 200 * 200 * 4)
        ctx.render(m, toBitmap: &out, rowBytes: 800, bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: nil)
        return stride(from: 0, to: out.count, by: 4).map { out[$0] }
    }

    private func at(_ px: [UInt8], _ x: Double, _ y: Double) -> Int { Int(px[Int(y * 200) * 200 + Int(x * 200)]) }

    // MARK: The edge

    func testTheEdgeMovesTheSameDistanceEverywhere() throws {
        // 0.3...0.7 pushed out by 0.09
        let out = try pixels(mask([box(0.3, 0.3, 0.7, 0.7)], grow: 0.5))
        for (x, y) in [(0.22, 0.5), (0.78, 0.5), (0.5, 0.22), (0.5, 0.78), (0.25, 0.25), (0.23, 0.31)] { XCTAssertEqual(at(out, x, y), 255, "\(x) \(y)") }
        for (x, y) in [(0.2, 0.5), (0.8, 0.5), (0.5, 0.2), (0.5, 0.8)] { XCTAssertEqual(at(out, x, y), 0, "\(x) \(y)") }
        XCTAssertEqual(at(out, 0.225, 0.225), 0, "the corner is round: the same distance from it, too")
        // and in
        let inside = try pixels(mask([box(0.3, 0.3, 0.7, 0.7)], grow: -0.5))
        for (x, y) in [(0.4, 0.5), (0.6, 0.5), (0.4, 0.4), (0.595, 0.595)] { XCTAssertEqual(at(inside, x, y), 255, "\(x) \(y)") }
        for (x, y) in [(0.38, 0.5), (0.62, 0.5), (0.5, 0.38), (0.38, 0.38)] { XCTAssertEqual(at(inside, x, y), 0, "\(x) \(y)") }
    }

    func testASlantedEdgeStaysSmooth() {
        // a long, slightly slanted line: the moved one has no steps
        let w = 300, h = 160
        var m = [UInt8](repeating: 0, count: w * h)
        func line(_ x: Int) -> Double { 60 + 0.075 * Double(x) }
        for y in 0..<h { for x in 0..<w { m[y * w + x] = UInt8(min(max(line(x) - Double(y), 0), 1) * 255) } }
        for d in [20.0, 3.3, -3.3, -20] {
            var n = m
            MaskGrow.move(&n, w, h, by: d)
            for x in 30..<270 {
                let end = (0..<h).reduce(0.0) { $0 + Double(n[$1 * w + x]) / 255 }
                XCTAssertEqual(end, line(x) + d * 1.0028, accuracy: 0.12, "column \(x), moved by \(d)")
            }
        }
    }

    /// Random pictures against the slow, exact answer.
    func testEveryPixelIsOnTheRightSide() {
        struct Dice: RandomNumberGenerator {
            var s: UInt64
            mutating func next() -> UInt64 { s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return s ^ (s >> 29) }
        }
        var dice = Dice(s: 11)
        let w = 60, h = 44
        for t in 0..<24 {
            var m = [UInt8](repeating: 0, count: w * h)
            for _ in 0..<4 {
                let x = Int.random(in: 3..<w - 12, using: &dice), y = Int.random(in: 3..<h - 12, using: &dice)
                let on = Int.random(in: 0..<4, using: &dice) > 0
                for b in y..<y + Int.random(in: 2...9, using: &dice) { for a in x..<x + Int.random(in: 6...9, using: &dice) { m[b * w + a] = on ? 255 : 0 } }
            }
            let d = Double.random(in: 1...9, using: &dice) * (t % 2 == 0 ? 1 : -1)
            var n = m
            MaskGrow.move(&n, w, h, by: d)
            let from = (0..<w * h).filter { (m[$0] > 0) == (d > 0) }
            for i in 0..<w * h {
                let far = from.map { f in hypot(Double(f % w - i % w), Double(f / w - i / w)) }.min() ?? .infinity
                let border = i % w < 14 || i / w < 14 || i % w > w - 15 || i / w > h - 15
                if d < 0 && border { continue }     // (white closer than 2 pixels to the edge doesn't spread there)
                if far < abs(d) - 1 { XCTAssertEqual(n[i], d > 0 ? 255 : 0, "\(t) \(i)") }
                if far > abs(d) + 1.3 { XCTAssertEqual(n[i], m[i], "\(t) \(i)") }
            }
        }
    }

    func testTheSoftEdgeGoesPastTheLine() throws {
        // today half of it is inside; all the way out the drawn shape is whole and fades only behind its line
        let s = box(0.35, 0.35, 0.65, 0.65)
        let before = try pixels(mask([s], grow: 0, feather: 1)), after = try pixels(mask([s], grow: 1, feather: 1))
        XCTAssertLessThan(at(before, 0.36, 0.5), 160)
        for (x, y) in [(0.355, 0.5), (0.5, 0.64), (0.36, 0.36), (0.64, 0.64)] { XCTAssertGreaterThanOrEqual(at(after, x, y), 252, "\(x) \(y)") }
        XCTAssertEqual(at(after, 0.35 - reach, 0.5), 128, accuracy: 6)
        // an ellipse of any size and softness
        for (rx, ry) in [(0.1, 0.1), (0.3, 0.3), (0.45, 0.2), (0.15, 0.4)] {
            for feather in [0, 0.3, 1.0] {
                let px = try pixels(oval(rx, ry, grow: 1, feather: feather))
                for k in 0..<16 {
                    let a = Double(k) / 16 * 2 * Double.pi
                    XCTAssertGreaterThanOrEqual(at(px, 0.5 + 0.98 * rx * cos(a), 0.5 + 0.98 * ry * sin(a)), 250, "\(rx) \(ry) \(feather) \(k)")
                }
            }
        }
    }

    func testWithoutItNothingChanges() throws {
        for feather in [0, 0.4] {
            var c = oval(0.3, 0.2, grow: 0, feather: feather)
            XCTAssertNil(c.grow)
            let was = try pixels(c)
            c.growth = 0.001
            let off = zip(was, try pixels(c)).map { abs(Int($0) - Int($1)) }.max() ?? 255
            XCTAssertLessThan(off, 40, "it starts from the same place")
        }
        let s = [box(0.1, 0.1, 0.6, 0.6), box(0.4, 0.4, 0.9, 0.9)]
        let off = zip(try pixels(mask(s, grow: 0)), try pixels(mask(s, grow: 0.002))).map { abs(Int($0) - Int($1)) }.max() ?? 255
        XCTAssertLessThan(off, 40)
    }

    // MARK: Shapes together

    func testShapesStayOneAndAHoleCloses() throws {
        // two over each other that weren't merged (keyframes): no gap opens between them on the way in
        let two = [box(0.1, 0.3, 0.52, 0.7), box(0.48, 0.3, 0.9, 0.7)]
        XCTAssertEqual(try pixels(mask(two, grow: -0.6)), try pixels(mask([box(0.1, 0.3, 0.9, 0.7)], grow: -0.6)))
        let ring = [box(0.2, 0.2, 0.8, 0.8), box(0.4, 0.4, 0.6, 0.6, hole: true)]
        let wide = try pixels(mask(ring, grow: 0.3)), full = try pixels(mask(ring, grow: 0.7)), thin = try pixels(mask(ring, grow: -0.3))
        XCTAssertEqual(at(wide, 0.5, 0.5), 0)
        XCTAssertEqual(at(wide, 0.42, 0.5), 255, "the hole is smaller")
        XCTAssertEqual(at(full, 0.5, 0.5), 255, "and gone")
        XCTAssertEqual(at(thin, 0.37, 0.5), 0, "the hole is bigger")
        XCTAssertEqual(at(thin, 0.3, 0.5), 255)
    }

    func testShrunkToNothingKeepsNothing() throws {
        for feather in [0, 0.5] {
            for c in [mask([box(0.45, 0.45, 0.55, 0.55)], grow: -1, feather: feather), oval(0.1, 0.1, grow: -1, feather: feather)] {
                XCTAssertEqual(try pixels(c).max(), 0)
                var other = c
                other.invert = true
                XCTAssertEqual(try pixels(other).min(), 255)
            }
        }
    }

    func testInvertMovesTheSameLine() throws {
        for feather in [0, 0.5] {
            let a = try pixels(mask([box(0.3, 0.3, 0.7, 0.7)], grow: 0.4, feather: feather))
            let b = try pixels(mask([box(0.3, 0.3, 0.7, 0.7)], grow: 0.4, feather: feather, invert: true))
            XCTAssertLessThanOrEqual(zip(a, b).map { abs(Int($0) + Int($1) - 255) }.max() ?? 255, 1)
        }
    }

    func testThePicturesEdgeIsNotAnEdge() throws {
        // someone cut off by the bottom of the frame stays cut off there
        let px = try pixels(mask([box(0.3, 0.4, 0.7, 1)], grow: -0.5))
        XCTAssertEqual(at(px, 0.5, 0.995), 255)
        XCTAssertEqual(at(px, 0.35, 0.995), 0)
        XCTAssertEqual(at(px, 0.5, 0.45), 0)
    }

    // MARK: Project

    private func tree<T: Encodable>(_ v: T) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(v)) }

    func testTheFile() throws {
        var c = mask([box(0.1, 0.1, 0.6, 0.6)], grow: 0)
        XCTAssertNil(try tree(c)["grow"], "an older project is saved as it was")
        var p = Project(name: "Grow")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5)]
        func needs(_ change: (inout Project) -> Void) -> [String] { var q = p; change(&q); return ProjectFormat.needed(by: q).needs }
        XCTAssertEqual(needs { $0.clips[0].crop = c }, [])
        c.growth = 0.4
        XCTAssertEqual(needs { $0.clips[0].crop = c }, ["crop.grow"])
        XCTAssertEqual(needs { $0.clips[0].keyframes = [Keyframe(t: 1, .crop(c))] }, ["crop.grow"])
        XCTAssertEqual(needs { $0.clips[0].crop = oval(0.2, 0.2, grow: -0.2, feather: 0) }, ["crop.grow"])
        XCTAssertEqual(needs { $0.clips[0].crop = c; $0.clips[0].crop?.kind = .rect }, [], "a rectangle doesn't use it")
        p.clips[0].crop = c
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back, p)
        XCTAssertFalse(back.isSealed)
        c.growth = 0
        XCTAssertNil(try tree(c)["grow"])
    }

    func testItMovesBetweenKeyframesAndResetTakesItAway() throws {
        var clip = Clip(mediaFile: "a.mov", sourceDuration: 10)
        clip.keyframes = [Keyframe(t: 2, .crop(mask([box(0.3, 0.3, 0.7, 0.7)], grow: 0)), ease: .linear),
                          Keyframe(t: 6, .crop(mask([box(0.3, 0.3, 0.7, 0.7)], grow: 0.8)), ease: .linear)]
        XCTAssertEqual(try XCTUnwrap(clip.crop(atSource: 4)).growth, 0.4, accuracy: 1e-9)
        XCTAssertNil(clip.crop(atSource: 2)?.grow)
        clip.clearCurve(at: 4)
        XCTAssertEqual(clip.keyframes.compactMap { $0.crop?.grow }, [])
    }

    @MainActor
    func testTheSliderIsOneStepBack() throws {
        var p = Project(name: "Grow")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5)]
        let m = EditorModel(project: p, store: ProjectStore())
        defer { m.tearDown() }
        m.selectedClipID = m.project.clips[0].id
        m.setCropShape(mask([box(0.1, 0.1, 0.4, 0.4)], grow: 0))
        m.liveEditBegan()
        for v in [0.1, 0.3, 0.5] { m.editCrop { $0.growth = v } }
        m.liveEditEnded()
        XCTAssertEqual(m.editedCrop?.growth, 0.5)
        XCTAssertEqual(m.editedCrop?.shapes, [box(0.1, 0.1, 0.4, 0.4)], "the points stay where they were drawn")
        m.undo()
        XCTAssertNil(m.editedCrop?.grow)
        XCTAssertEqual(m.editedCrop?.shapes, [box(0.1, 0.1, 0.4, 0.4)])
    }

    /// The box a lens effect bends in goes with the ellipse's edge.
    func testTheLensBoxFollows() {
        let c = oval(0.2, 0.1, grow: 0.5, feather: 0), b = c.box(size)
        XCTAssertEqual(b.width, 200 * (0.4 + reach), accuracy: 0.01)
        XCTAssertEqual(b.height, 200 * (0.2 + reach), accuracy: 0.01)
        XCTAssertEqual(oval(0.2, 0.1, grow: 0, feather: 0).box(size).width, 80, accuracy: 0.01)
    }

    func testMovingTheEdgeIsQuick() {
        // a full size mask (in a debug build; a phone's release build takes a few milliseconds)
        var m = [UInt8](repeating: 0, count: 1024 * 576)
        for y in 150..<420 { for x in 300..<700 { m[y * 1024 + x] = 255 } }
        measure { var n = m; MaskGrow.move(&n, 1024, 576, by: 60) }
    }
}
