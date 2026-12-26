import AVFoundation
import CoreImage
import UIKit
import XCTest
@testable import Bombocut

/// A drawn mask of several shapes, the picked point and deleting it (iOS 1.6 13, CropShapes / CurveMask / CurveFinger).
/// Krystof 2026-12-26: "I want to draw more shapes in Draw mode. The operation between them is Merge." "I want to see
/// which point is active." "And to delete a point by tapping the one I have picked again."
final class CropShapesTests: XCTestCase {
    // MARK: Shapes

    /// A rectangle, drawn clockwise or the other way round.
    private func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, back: Bool = false) -> CropShape {
        let p = [CropPoint(x: x0, y: y0), CropPoint(x: x1, y: y0), CropPoint(x: x1, y: y1), CropPoint(x: x0, y: y1)]
        return CropShape(points: back ? p.reversed() : p, closed: true)
    }

    private func mask(_ shapes: [CropShape], feather: Double = 0, invert: Bool = false, choppy: Bool = true) -> CropRect {
        var c = CropRect()
        c.kind = .curve
        c.choppy = choppy
        c.shapes = shapes
        c.feather = feather
        c.invert = invert
        return c
    }

    private let size = CGSize(width: 200, height: 200)
    private let ctx = CIContext(options: [.workingColorSpace: NSNull()])

    /// The mask's brightness, all of it, rows from the top.
    private func pixels(_ c: CropRect) throws -> [UInt8] {
        let m = try XCTUnwrap(CropShapeMask.mask(c, size))
        var out = [UInt8](repeating: 0, count: 200 * 200 * 4)
        ctx.render(m, toBitmap: &out, rowBytes: 800, bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: nil)
        return stride(from: 0, to: out.count, by: 4).map { out[$0] }
    }

    private func at(_ px: [UInt8], _ x: Double, _ y: Double) -> UInt8 { px[Int(y * 200) * 200 + Int(x * 200)] }

    func testOverlappingShapesMergeWithoutHoles() throws {
        // two and three over each other, the second one drawn the other way round
        for back in [false, true] {
            let two = try pixels(mask([box(0.1, 0.1, 0.6, 0.6), box(0.4, 0.4, 0.9, 0.9, back: back)]))
            let three = try pixels(mask([box(0.1, 0.1, 0.6, 0.6), box(0.4, 0.4, 0.9, 0.9, back: back), box(0.3, 0.3, 0.7, 0.7)]))
            for px in [two, three] {
                XCTAssertEqual(at(px, 0.2, 0.2), 255)
                XCTAssertEqual(at(px, 0.5, 0.5), 255, "both of them: full, no hole")
                XCTAssertEqual(at(px, 0.8, 0.8), 255)
                XCTAssertEqual(at(px, 0.8, 0.2), 0)
                XCTAssertEqual(at(px, 0.02, 0.98), 0)
            }
        }
    }

    func testFeatherAndInvertAreForTheWholeMask() throws {
        // two halves that overlap in the middle are one box: the same soft edge, nothing darker where they meet
        let halves = [box(0.2, 0.2, 0.55, 0.8), box(0.45, 0.2, 0.8, 0.8, back: true)]
        for invert in [false, true] {
            let a = try pixels(mask(halves, feather: 0.6, invert: invert)), b = try pixels(mask([box(0.2, 0.2, 0.8, 0.8)], feather: 0.6, invert: invert))
            let off = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 255
            XCTAssertLessThanOrEqual(off, 1)
            XCTAssertEqual(at(a, 0.5, 0.5), invert ? 0 : 255)
        }
    }

    func testAShapeStillBeingTappedKeepsNothingOfItsOwn() throws {
        let one = box(0.2, 0.2, 0.6, 0.6), dots = CropShape(points: [CropPoint(x: 0.8, y: 0.8), CropPoint(x: 0.9, y: 0.9)], closed: false)
        XCTAssertEqual(try pixels(mask([one, dots])), try pixels(mask([one])))
        XCTAssertTrue(mask([dots]).keepsAll)
        XCTAssertFalse(mask([dots, one]).keepsAll)
        XCTAssertFalse(mask([one]).keepsAll)
    }

    // MARK: The file

    private func tree<T: Encodable>(_ v: T) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: ProjectCoder.encode(v)) }

    func testOneShapeIsSavedAsBefore() throws {
        let c = mask([box(0.1, 0.1, 0.6, 0.6)])
        XCTAssertNil(c.moreShapes)
        XCTAssertNil(try tree(c)["moreShapes"])
        XCTAssertEqual(try tree(c)["points"], try tree(box(0.1, 0.1, 0.6, 0.6).points))
        XCTAssertEqual(try tree(c)["closed"], .bool(true))
        // and a mask from before is one shape
        let old = #"{"kind":"curve","points":[{"x":0.1,"y":0.1},{"x":0.9,"y":0.1},{"x":0.5,"y":0.9}]}"#
        let was = try JSONDecoder().decode(CropRect.self, from: Data(old.utf8))
        XCTAssertEqual(was.shapes.count, 1)
        XCTAssertTrue(was.shapes[0].closed)
    }

    func testMoreShapesAreSavedAndAskForThisVersion() throws {
        var p = Project(name: "Shapes")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5)]
        let two = mask([box(0.1, 0.1, 0.6, 0.6), box(0.4, 0.4, 0.9, 0.9)])
        func needs(_ change: (inout Project) -> Void) -> [String] { var q = p; change(&q); return ProjectFormat.needed(by: q).needs }
        XCTAssertEqual(needs { $0.clips[0].crop = mask([box(0.1, 0.1, 0.6, 0.6)]) }, [])
        XCTAssertEqual(needs { $0.clips[0].crop = two }, ["crop.shapes"])
        XCTAssertEqual(needs { $0.clips[0].keyframes = [Keyframe(t: 1, .crop(two))] }, ["crop.shapes"])
        XCTAssertEqual(needs { var o = Overlay(kind: .image(file: "a.png"), start: 0, duration: 2); o.crop = two; $0.overlays = [o] }, ["crop.shapes"])
        XCTAssertEqual(needs { var s = ClipStack(clipIDs: [$0.clips[0].id]); s.crop = two; $0.stacks = [s] }, ["crop.shapes"])
        // put aside under a Rectangle, or only a stray point beside the first shape: older versions show it right
        XCTAssertEqual(needs { $0.clips[0].crop = two; $0.clips[0].crop?.kind = .rect }, [])
        let stray = mask([box(0.1, 0.1, 0.6, 0.6), CropShape(points: [CropPoint(x: 0.9, y: 0.9)], closed: false)])
        XCTAssertEqual(needs { $0.clips[0].crop = stray }, [])

        p.clips[0].crop = two
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(back, p)
        XCTAssertFalse(back.isSealed)
        XCTAssertEqual(back.clips[0].crop?.shapes.count, 2)
    }

    // MARK: Adding and deleting with keyframes

    private func moving(choppy: Bool = true) -> Clip {
        var c = Clip(mediaFile: "a.mov", sourceDuration: 10)
        c.keyframes = [Keyframe(t: 2, .crop(mask([box(0.1, 0.1, 0.3, 0.3)], choppy: choppy)), ease: .linear),
                       Keyframe(t: 6, .crop(mask([box(0.5, 0.5, 0.9, 0.9)], choppy: choppy)), ease: .linear)]
        return c
    }

    private func forms(_ c: Clip) -> [[Int]] { c.keyframes.compactMap(\.crop).map { $0.shapes.map(\.points.count) } }

    func testEveryShapeMovesBetweenKeyframes() throws {
        var c = moving()
        c.editCurve(at: 6, .add(box(0.0, 0.0, 0.2, 0.2)))
        XCTAssertEqual(forms(c), [[4, 4], [4, 4]])
        // moved on the second keyframe only: halfway there in between
        c.editCrop(at: 6) { $0.shapes[1].points = $0.shapes[1].points.map { CropPoint(x: $0.x + 0.4, y: $0.y) } }
        let mid = try XCTUnwrap(c.crop(atSource: 4))
        XCTAssertEqual(mid.shapes[0].points[0].x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(mid.shapes[1].points[0].x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(mid.shapes[1].points[0].y, 0, accuracy: 1e-9)
    }

    func testAPointGoesInAndOutOnEveryKeyframe() throws {
        for choppy in [true, false] {
            var c = moving(choppy: choppy)
            // between two keyframes: a new one there, and the point on all three
            c.editCurve(at: 4, .insert(CropPoint(x: 0.45, y: 0.2), shape: 0, at: 1, along: 0.25))
            XCTAssertEqual(forms(c), [[5], [5], [5]])
            XCTAssertEqual(c.crop(atSource: 4)?.points[1], CropPoint(x: 0.45, y: 0.2), "where the finger tapped")
            // on the others on their own line, so what they show stays
            let first = try XCTUnwrap(c.crop(atSource: 2)?.points[1])
            let line = CropCurve.point([CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.3, y: 0.1), CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.1, y: 0.3)],
                                       side: 0, along: 0.25, choppy: choppy)
            XCTAssertEqual(first.x, Double(line.x), accuracy: 1e-9)
            XCTAssertEqual(first.y, Double(line.y), accuracy: 1e-9)
            if choppy { XCTAssertEqual(first.x, 0.15, accuracy: 1e-9); XCTAssertEqual(first.y, 0.1, accuracy: 1e-9) }
            c.editCurve(at: 2, .remove(shape: 0, at: 1))
            XCTAssertEqual(forms(c), [[4], [4], [4]])
            XCTAssertEqual(c.crop(atSource: 6)?.points, box(0.5, 0.5, 0.9, 0.9).points, "back as it was")
        }
    }

    func testAShapeWithoutAnInsideGoes() {
        // a finished shape loses its third point: all of it goes, on every keyframe, and the other one stays
        var c = moving()
        c.editCurve(at: 2, .add(CropShape(points: Array(box(0, 0, 1, 1).points.prefix(3)), closed: true)))
        c.editCurve(at: 2, .remove(shape: 1, at: 0))
        XCTAssertEqual(forms(c), [[4], [4]])
        // one still being tapped just loses the point, down to the last one
        var open = mask([CropShape(points: [CropPoint(x: 0, y: 0), CropPoint(x: 1, y: 0), CropPoint(x: 1, y: 1)], closed: false)])
        for left in [2, 1] {
            open.apply(.remove(shape: 0, at: 0))
            XCTAssertEqual(open.points.count, left)
            XCTAssertFalse(open.closed)
        }
        open.apply(.remove(shape: 0, at: 0))
        XCTAssertTrue(open.shapes.isEmpty)
        // the first shape goes: the next one takes its place in the file
        var two = mask([CropShape(points: Array(box(0, 0, 1, 1).points.prefix(3)), closed: true), box(0.2, 0.2, 0.4, 0.4)])
        two.apply(.remove(shape: 0, at: 2))
        XCTAssertEqual(two, mask([box(0.2, 0.2, 0.4, 0.4)]))
    }

    func testAnOlderMaskWithOtherPointsOnAKeyframeStaysAsItWas() {
        var c = moving()
        c.keyframes[1].crop?.points.removeLast()
        XCTAssertEqual(c.crop(atSource: 4)?.points, box(0.1, 0.1, 0.3, 0.3).points, "it holds until the next one, as before")
        c.editCurve(at: 2, .remove(shape: 0, at: 0))
        XCTAssertEqual(forms(c), [[3], [3]])
        // one more shape still goes to both, and that one moves
        c.keyframes[1].crop?.points.append(CropPoint(x: 0.7, y: 0.7))
        c.editCurve(at: 2, .add(box(0, 0, 0.1, 0.1)))
        XCTAssertEqual(forms(c), [[3, 4], [4, 4]])
    }

    func testSharedKeyframesKeepTheShapes() throws {
        var c = moving()
        c.editCurve(at: 2, .add(box(0.0, 0.0, 0.2, 0.2)))
        c.keyframes.append(Keyframe(t: 3, .move(ClipTransform(x: 0.2))))
        c.keyframes.append(Keyframe(t: 8, .move(ClipTransform(x: 0.4))))
        c.keyframes.sortByTime()
        XCTAssertEqual(try ProjectCoder.decode(Clip.self, from: ProjectCoder.encode(c)), c)
        // somebody moved only the second shape in the shared list: that counts
        var shared = c.sharedKeyframes
        shared[0].crop?.moreShapes?[0].points[0].x = 0.05
        XCTAssertFalse(shared[0].isClose(to: c.sharedKeyframes[0], nil))
    }

    // MARK: What a tap means

    private typealias Shape = CurveMask.Shape
    private typealias Spot = CurveMask.Spot
    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private var a: Shape { Shape(points: [p(100, 100), p(200, 100), p(200, 200), p(100, 200)], closed: true) }
    private var b: Shape { Shape(points: [p(150, 150), p(300, 150), p(300, 300), p(150, 300)], closed: true) }
    private func tap(_ x: CGFloat, _ y: CGFloat, _ s: [Shape], picked: Spot? = nil, held: Bool = false) -> CurveMask.Tap {
        CurveMask.tap(p(x, y), s, choppy: true, picked: picked, held: held)
    }

    func testPickThenDelete() {
        let at = Spot(shape: 0, index: 2)
        XCTAssertEqual(tap(203, 197, [a, b]), .pick(at))
        XCTAssertEqual(tap(203, 197, [a, b], picked: at), .remove(at))
        XCTAssertEqual(tap(203, 197, [a, b], picked: at, held: true), .none, "resting on it deletes nothing")
        XCTAssertEqual(tap(203, 197, [a, b], picked: Spot(shape: 1, index: 0)), .pick(at), "another one: only picked")
        // a point inside the other shape can be picked too
        XCTAssertEqual(tap(152, 148, [a, b]), .pick(Spot(shape: 1, index: 0)))
        // the second tap slipped to halfway between two points: still the picked one
        let close = Shape(points: [p(100, 100), p(120, 100), p(200, 200)], closed: true)
        XCTAssertEqual(tap(111, 100, [close], picked: Spot(shape: 0, index: 0)), .remove(Spot(shape: 0, index: 0)))
        // elsewhere: not picked any more, and only then a tap starts another shape
        XCTAssertEqual(tap(400, 400, [a, b], picked: at), .unpick)
        XCTAssertEqual(tap(400, 400, [a, b]), .start)
        XCTAssertEqual(tap(125, 160, [a, b], picked: at), .unpick)
        XCTAssertEqual(tap(125, 160, [a, b]), .none)
    }

    func testClosingComesBeforeDeleting() {
        let open = Shape(points: [p(20, 20), p(80, 20), p(80, 80)], closed: false)
        XCTAssertEqual(tap(22, 18, [a, open], picked: Spot(shape: 1, index: 0)), .close(shape: 1))
        // its other points can be deleted
        XCTAssertEqual(tap(80, 80, [a, open], picked: Spot(shape: 1, index: 2)), .remove(Spot(shape: 1, index: 2)))
        // two points: nothing to close yet
        let two = Shape(points: [p(20, 20), p(80, 20)], closed: false)
        XCTAssertEqual(tap(22, 18, [a, two], picked: Spot(shape: 1, index: 0)), .remove(Spot(shape: 1, index: 0)))
    }

    func testAShapeGoesOnOverTheOthers() {
        let open = Shape(points: [p(20, 20), p(80, 20)], closed: false)
        // over the line and a point of a finished one: its next point
        XCTAssertEqual(tap(150, 100, [a, open], picked: Spot(shape: 1, index: 1)), .append(shape: 1))
        XCTAssertEqual(tap(200, 100, [a, open], picked: Spot(shape: 1, index: 1)), .append(shape: 1))
        // a single point (maybe a slip): a tap on another shape's point still means that point
        let one = Shape(points: [p(20, 20)], closed: false)
        XCTAssertEqual(tap(200, 100, [a, one]), .pick(Spot(shape: 0, index: 1)))
    }

    func testASmoothLineIsMeasuredWhereItIsDrawn() throws {
        // the rounded line bulges out over the straight join between two points
        let pts = a.points
        let on = CropCurve.point(pts, side: 0, along: 0.5, choppy: false)
        XCTAssertLessThan(on.y, 90)
        let side = try XCTUnwrap(CurveMask.nearestSide(on, pts, choppy: false))
        XCTAssertEqual(side.index, 1)
        XCTAssertEqual(side.along, 0.5, accuracy: 0.02)
        XCTAssertLessThan(side.distance, 1)
    }

    func testWhatADragTakes() {
        func grab(_ x: CGFloat, _ y: CGFloat, _ s: [Shape], picked: Spot? = nil, draws: Bool = false) -> CurveMask.Grab {
            CurveMask.grab(p(x, y), s, choppy: true, picked: picked, draws: draws)
        }
        XCTAssertEqual(grab(198, 198, [a, b]), .point(Spot(shape: 0, index: 2)))
        XCTAssertEqual(grab(125, 125, [a, b]), .shape(0))
        XCTAssertEqual(grab(270, 270, [a, b]), .shape(1))
        XCTAssertEqual(grab(170, 175, [a, b]), .shape(0), "in both: the smaller one")
        XCTAssertEqual(grab(20, 20, [a, b]), .none)
        // Draw: always a stroke, also from a point of the shape it joins; only the picked point moves
        XCTAssertEqual(grab(198, 198, [a, b], draws: true), .stroke)
        XCTAssertEqual(grab(125, 125, [a, b], draws: true), .stroke)
        XCTAssertEqual(grab(198, 198, [a, b], picked: Spot(shape: 0, index: 2), draws: true), .point(Spot(shape: 0, index: 2)))
    }

    // MARK: A real finger

    func testATapMaySlipAndANudgeIsNoTap() {
        // a quick tap slips four points
        var f = CurveFinger()
        f.down(p(100, 100), 10)
        XCTAssertEqual(f.move(p(102, 101), 10.03), .none)
        XCTAssertEqual(f.move(p(104, 101), 10.06), .none)
        XCTAssertEqual(f.up(10.09), .tapped(p(100, 100), held: false))
        // the finger rests, then moves the point by three points: a drag, never a tap
        f.down(p(100, 100), 20)
        XCTAssertEqual(f.move(p(101, 100), 20.4), .none)
        XCTAssertEqual(f.move(p(103, 100), 20.5), .began(p(100, 100), p(103, 100)))
        XCTAssertEqual(f.move(p(101, 100), 20.6), .moved(p(101, 100)))
        XCTAssertEqual(f.up(20.7), .ended)
        // it rests and lifts again: nothing is deleted (`held`)
        f.down(p(100, 100), 30)
        XCTAssertEqual(f.up(30.5), .tapped(p(100, 100), held: true))
        // a quick drag
        f.down(p(100, 100), 40)
        XCTAssertEqual(f.move(p(108, 100), 40.03), .began(p(100, 100), p(108, 100)))
        XCTAssertEqual(f.up(40.1), .ended)
    }

    func testASecondFingerTakesItBack() {
        var f = CurveFinger()
        f.down(p(100, 100), 10)
        XCTAssertEqual(f.spoil(10.05), .spoiled(undo: true))
        XCTAssertEqual(f.up(10.2), .none, "the first finger lifting is no tap")
        // moved a little before the other one landed
        f.down(p(100, 100), 20)
        _ = f.move(p(110, 100), 20.05)
        XCTAssertEqual(f.spoil(20.1), .spoiled(undo: true))
        XCTAssertEqual(f.move(p(150, 100), 20.2), .none)
        // a long drag stays where it got to
        f.down(p(100, 100), 30)
        _ = f.move(p(110, 100), 30.05)
        XCTAssertEqual(f.spoil(32), .spoiled(undo: false))
    }

    // MARK: The finished picture

    /// Which of the places show the video (true) and which the background, on a finished frame.
    private func kept(_ pb: CVPixelBuffer, _ places: [(Double, Double)]) -> [Bool] {
        let s = CGColorSpace(name: CGColorSpace.itur_709)!, c = CIContext(), img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: s])
        return places.map { x, y in
            var px = [UInt8](repeating: 0, count: 4)
            c.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: Int(x * 180), y: Int((1 - y) * 320), width: 1, height: 1), format: .RGBA8, colorSpace: s)
            return !(px[0] > 200 && px[1] < 60 && px[2] > 200)
        }
    }

    /// The merged mask is the same on a clip, a layer and a Stack, mirrored too, in the preview's frames and in the file.
    func testClipLayerStackAndExportShowTheSameMask() async throws {
        let file = try await TestMedia.video(seconds: 2)
        defer { TestMedia.remove([file]) }
        let places = [(0.2, 0.2), (0.5, 0.5), (0.8, 0.8), (0.8, 0.2), (0.2, 0.8), (0.03, 0.03)]
        for flip in [false, true] {
            var m = mask([box(0.1, 0.1, 0.6, 0.6), box(0.4, 0.4, 0.9, 0.9, back: true)])
            m.flipX = flip
            let want = flip ? [false, true, false, true, true, false] : [true, true, true, false, false, false]
            for what in ["clip", "layer", "stack"] {
                var p = Project(name: what)
                p.background = [1, 0, 1]
                p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
                p.clips[0].aspect = 9.0 / 16
                switch what {
                case "clip": p.clips[0].crop = m
                case "stack":
                    p.clips.append(p.clips[0])
                    p.clips[1].id = UUID()
                    p.stacks = [ClipStack(clipIDs: p.clips.map(\.id))]
                    p.stacks[0].crop = m
                default:
                    p.clips[0].transform.x = 3
                    var o = Overlay(kind: .video(file: file, sourceDuration: 2, inPoint: 0), start: 0, duration: 2)
                    o.aspect = 9.0 / 16
                    o.transform.scale = 1 / o.baseFraction(canvasAspect: 9.0 / 16).width
                    o.crop = m
                    p.overlays = [o]
                }
                LookStore.shared.update(p.clips)
                StackStore.shared.update(p)
                OverlayStore.shared.update(p)
                let built = try await CompositionBuilder.build(project: p, renderSize: CGSize(width: 180, height: 320), fps: 30, light: false, hdr: false)
                let out = AVAssetReaderVideoCompositionOutput(videoTracks: try await built.composition.loadTracks(withMediaType: .video),
                                                              videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                out.videoComposition = built.videoComposition
                let reader = try AVAssetReader(asset: built.composition)
                reader.add(out)
                XCTAssertTrue(reader.startReading())
                let shown = try XCTUnwrap(out.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer))
                XCTAssertEqual(kept(shown, places), want, "\(what), mirrored \(flip)")
                reader.cancelReading()

                let url = try await Exporter().export(project: p, settings: ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 4, hevc: false),
                                                      endCard: false) { _ in }
                defer { try? FileManager.default.removeItem(at: url) }
                let asset = AVURLAsset(url: url), file = try AVAssetReader(asset: asset)
                let track = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0],
                                                     outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                file.add(track)
                XCTAssertTrue(file.startReading())
                let saved = try XCTUnwrap(track.copyNextSampleBuffer().flatMap(CMSampleBufferGetImageBuffer))
                XCTAssertEqual(kept(saved, places), want, "\(what) in the file, mirrored \(flip)")
                file.cancelReading()
            }
        }
    }

    // MARK: In the editor

    @MainActor
    private func editor() -> EditorModel {
        var p = Project(name: "Shapes")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5), Clip(mediaFile: "b.mov", sourceDuration: 5), Clip(mediaFile: "c.mov", sourceDuration: 5)]
        p.stacks = [ClipStack(clipIDs: [p.clips[1].id, p.clips[2].id])]
        p.overlays = [Overlay(kind: .image(file: "pic.png"), start: 0, duration: 4)]
        let m = EditorModel(project: p, store: ProjectStore())
        m.transformTab = .crop
        m.transformPanelOpen = true
        return m
    }

    @MainActor
    func testEveryStrokeIsOneStepAndResetStartsOver() throws {
        let m = editor()
        defer { m.tearDown() }
        for what in ["clip", "layer", "stack"] {
            switch what {
            case "clip": m.selectedClipID = m.project.clips[0].id
            case "layer": m.selectOverlay(m.project.overlays[0].id)
            default: m.selectStack(m.project.stacks[0].id)
            }
            m.scrub(to: what == "stack" ? 6 : 1)
            m.setCropShape(mask([]))
            m.editCurve(.add(box(0.1, 0.1, 0.5, 0.5)))
            m.editCurve(.add(box(0.4, 0.4, 0.8, 0.8)))
            m.editCurve(.add(box(0.7, 0.1, 0.9, 0.2)))
            XCTAssertEqual(m.editedCrop?.shapes.count, 3, what)
            m.undo()
            XCTAssertEqual(m.editedCrop?.shapes.count, 2, what)
            m.undo()
            XCTAssertEqual(m.editedCrop?.shapes.count, 1, what)
            m.redo()
            XCTAssertEqual(m.editedCrop?.shapes.count, 2, what)
            // on a keyframe, then a second one: Reset clears the mask on both, in one step
            m.toggleAnyKeyframe()
            m.scrub(to: what == "stack" ? 8 : 3)
            m.liveEditBegan()
            m.editCrop { $0.shapes[1].points[0].x = 0.3 }
            m.liveEditEnded()
            m.editCurve(.remove(shape: 1, at: 1))
            func keys() -> [CropRect] {
                (what == "clip" ? m.project.clips[0].keyframes : what == "layer" ? m.project.overlays[0].keyframes : m.project.stacks[0].keyframes).compactMap(\.crop)
            }
            XCTAssertEqual(keys().map { $0.shapes.map(\.points.count) }, [[4, 3], [4, 3]], what)
            m.resetCurve()
            XCTAssertEqual(keys().map(\.shapes.count), [0, 0], what)
            m.undo()
            XCTAssertEqual(keys().map(\.shapes.count), [2, 2], what)
        }
    }

    @MainActor
    func testATakenBackDragLeavesNoStep() {
        let m = editor()
        defer { m.tearDown() }
        m.selectedClipID = m.project.clips[0].id
        m.setCropShape(mask([box(0.1, 0.1, 0.5, 0.5)]))
        let was = m.project.clips
        m.liveEditBegan()
        m.editCrop { $0.shapes[0].points[0].x = 0.4 }
        m.liveEditCancelled()
        XCTAssertEqual(m.project.clips, was)
        m.undo()
        XCTAssertNil(m.project.clips[0].crop, "the step before is the mask itself")
    }

    func testThePickedPointGoesWithItsMask() {
        let id = UUID(), c = mask([box(0, 0, 1, 1), box(0, 0, 0.5, 0.5)])
        let pick = CurvePick(.init(shape: 1, index: 2), id, c)
        XCTAssertEqual(pick.here(id, c), .init(shape: 1, index: 2))
        XCTAssertNil(pick.here(UUID(), c), "another clip")
        var less = c
        less.apply(.remove(shape: 0, at: 0))
        XCTAssertNil(pick.here(id, less), "other points: Undo, Reset")
    }
}
