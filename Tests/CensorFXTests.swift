import XCTest
import CoreImage
@testable import Bombocut

/// iOS 1.5 09 Censor Blur (was Mosaic Blur): old projects, the followed area and its cache, faces, and where the
/// areas land on the picture the export draws.
final class CensorFXTests: XCTestCase {
    // MARK: Old projects

    func testOldMosaicOpensAsCensorBlur() throws {
        let fx = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"mosaic","mosaic":{"blockSize":0.7}}"#.utf8))
        XCTAssertEqual(fx.kind, .censor)
        XCTAssertEqual(fx.censorSettings.blockSize, 0.7)
        XCTAssertEqual(fx.censorSettings.area, .whole)
        XCTAssertEqual(fx.censorSettings.style, .pixels)
        XCTAssertTrue(fx.censorSettings.coversWhole)
        // saved the old way too (Android and Mac read "mosaic")
        let json = String(decoding: try JSONEncoder().encode(fx), as: UTF8.self)
        XCTAssertTrue(json.contains(#""kind":"mosaic""#))
        XCTAssertTrue(json.contains(#""mosaic":{"#))
        XCTAssertEqual(FXKind.censor.title, "Censor Blur")
    }

    func testRememberedLeavesTheAnalysesBehind() {
        var c = CensorFX()
        c.area = .ellipse
        c.track = true
        c.faces = true
        c.areaTrack = CensorAreaTrack(file: "a.mov", t0: 0, t1: 2, anchor: 0, box: c.box, samples: [])
        c.faceTrack = CensorFaceTrack(file: "a.mov", t0: 0, t1: 2, faces: [])
        let r = c.remembered
        XCTAssertNil(r.areaTrack)
        XCTAssertNil(r.faceTrack)
        XCTAssertFalse(r.track)
        XCTAssertFalse(r.faces)
        XCTAssertEqual(r.area, .ellipse)
    }

    // MARK: The followed area and its cache

    private func followed() -> CensorFX {
        var c = CensorFX()
        c.area = .rect
        c.track = true
        c.box = CensorBox(x: 0.2, y: 0.2, w: 0.2, h: 0.2)
        c.anchor = 1
        // the subject goes right by 0.3 and gets twice as big between 1 s and 3 s
        let samples = [TrackSample(t: 0, x: 0.3, y: 0.3, w: 0.1, h: 0.1),
                       TrackSample(t: 1, x: 0.3, y: 0.3, w: 0.1, h: 0.1),
                       TrackSample(t: 3, x: 0.6, y: 0.3, w: 0.2, h: 0.2)]
        c.areaTrack = CensorAreaTrack(file: "a.mov", t0: 0, t1: 3, anchor: 1, box: c.box, samples: samples)
        return c
    }

    func testAreaFollowsTheSubjectNotThePicture() {
        let c = followed()
        let at1 = c.areaBox(at: 1, file: "a.mov")
        XCTAssertEqual(at1.midX, 0.3, accuracy: 1e-9)
        XCTAssertEqual(at1.width, 0.2, accuracy: 1e-9)
        let at3 = c.areaBox(at: 3, file: "a.mov")
        XCTAssertEqual(at3.midX, 0.6, accuracy: 1e-9)
        XCTAssertEqual(at3.midY, 0.3, accuracy: 1e-9)
        XCTAssertEqual(at3.width, 0.2, accuracy: 1e-9)        // keeps its size (iOS 1.5 11)
        var grows = c
        grows.scale = true
        XCTAssertEqual(grows.areaBox(at: 3, file: "a.mov").width, 0.4, accuracy: 1e-9)
        XCTAssertEqual(grows.areaBox(at: 3, file: "a.mov").height, 0.4, accuracy: 1e-9)
        let at2 = c.areaBox(at: 2, file: "a.mov")
        XCTAssertEqual(at2.midX, 0.45, accuracy: 1e-9)
        // off: where it was drawn
        var off = c
        off.track = false
        XCTAssertEqual(off.areaBox(at: 3, file: "a.mov"), c.box.rect)
    }

    func testAreaCacheGoesStale() {
        let c = followed()
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0, t1: 3), .ready)
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0.5, t1: 2.5), .ready)      // trimmed shorter: still covers it
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0, t1: 4), .stale)          // trimmed longer
        XCTAssertEqual(c.areaState(file: "b.mov", t0: 0, t1: 3), .stale)          // other footage
        var moved = c
        moved.box.x = 0.5                                                         // drawn again
        XCTAssertEqual(moved.areaState(file: "a.mov", t0: 0, t1: 3), .stale)
        XCTAssertEqual(moved.areaBox(at: 3, file: "a.mov"), moved.box.rect)       // a stale path is not used
        var redrawnLater = c
        redrawnLater.anchor = 2
        XCTAssertEqual(redrawnLater.areaState(file: "a.mov", t0: 0, t1: 3), .stale)
        var none = c
        none.areaTrack = nil
        XCTAssertEqual(none.areaState(file: "a.mov", t0: 0, t1: 3), .none)
        // copied to a clip of another file (Apply to): the path isn't used there
        XCTAssertEqual(c.areaBox(at: 3, file: "b.mov"), c.box.rect)
    }

    // MARK: Faces

    func testFacesJoinIntoOnePathEach() {
        // two faces, left one walking right, right one still; the right one is missed for one look
        var frames: [(t: Double, boxes: [TrackSample])] = []
        for k in 0..<10 {
            let t = Double(k) * 0.1
            var boxes = [TrackSample(t: t, x: 0.2 + 0.01 * Double(k), y: 0.4, w: 0.1, h: 0.12)]
            if k != 5 { boxes.append(TrackSample(t: t, x: 0.75, y: 0.35, w: 0.08, h: 0.1)) }
            frames.append((t, boxes))
        }
        let paths = CensorFaces.link(frames)
        XCTAssertEqual(paths.count, 2)
        XCTAssertEqual(paths.map(\.count).sorted(), [9, 10])
        // a face far away is another face
        frames.append((1.0, [TrackSample(t: 1, x: 0.5, y: 0.8, w: 0.05, h: 0.05)]))
        XCTAssertEqual(CensorFaces.link(frames).count, 3)
    }

    func testFaceAreasCoverTheFaceAndStopAfterIt() {
        var c = CensorFX()
        c.faces = true
        c.area = .none
        c.faceTrack = CensorFaceTrack(file: "a.mov", t0: 0, t1: 5, faces: [
            [TrackSample(t: 1, x: 0.5, y: 0.5, w: 0.1, h: 0.1), TrackSample(t: 2, x: 0.6, y: 0.5, w: 0.1, h: 0.1)],
        ])
        XCTAssertEqual(c.faceBoxes(at: 1.5, file: "a.mov").count, 1)
        let b = c.faceBoxes(at: 1.5, file: "a.mov")[0]
        XCTAssertEqual(b.midX, 0.55, accuracy: 1e-9)
        XCTAssertGreaterThan(b.width, 0.1)                         // bigger than the face itself
        XCTAssertGreaterThan(b.height, 0.1)
        XCTAssertEqual(c.faceBoxes(at: 2.2, file: "a.mov").count, 1)   // held a moment after it is gone
        XCTAssertTrue(c.faceBoxes(at: 3, file: "a.mov").isEmpty)
        XCTAssertTrue(c.faceBoxes(at: 0.2, file: "a.mov").isEmpty)
        XCTAssertTrue(c.faceBoxes(at: 1.5, file: "b.mov").isEmpty)
        let regions = c.regions(at: 1.5, file: "a.mov", size: CGSize(width: 1000, height: 500))
        XCTAssertEqual(regions.count, 1)
        XCTAssertTrue(regions[0].ellipse)
        c.faces = false
        XCTAssertTrue(c.regions(at: 1.5, file: "a.mov", size: CGSize(width: 1000, height: 500)).isEmpty)
        XCTAssertTrue(c.coversNothing)
    }

    // MARK: Censor stripe (eyes)

    func testEyeBarLiesAlongTheEyesInExportPixels() {
        // eyes level, 0.1 of the width apart, in the middle of a 1000 x 500 picture
        let e = EyeSample(t: 0, lx: 0.45, ly: 0.5, rx: 0.55, ry: 0.5)
        let b = CensorEyes.bar(e, size: CGSize(width: 1000, height: 500), thickness: 0, width: 0)
        XCTAssertEqual(b.center.x, 500, accuracy: 1e-6)
        XCTAssertEqual(b.center.y, 250, accuracy: 1e-6)
        XCTAssertEqual(b.angle, 0, accuracy: 1e-9)
        XCTAssertEqual(b.length, 160, accuracy: 1e-6)          // past both eyes
        XCTAssertEqual(b.thickness, 30, accuracy: 1e-6)
        // the head tilted: the right eye higher on screen (smaller top-left y) is a turn up (y up)
        let tilted = CensorEyes.bar(EyeSample(t: 0, lx: 0.45, ly: 0.55, rx: 0.55, ry: 0.45), size: CGSize(width: 1000, height: 1000),
                                    thickness: 0.5, width: 0.5)
        XCTAssertEqual(tilted.angle, .pi / 4, accuracy: 1e-9)
        // the eyes the other way round make the same bar
        let swapped = CensorEyes.bar(EyeSample(t: 0, lx: 0.55, ly: 0.45, rx: 0.45, ry: 0.55), size: CGSize(width: 1000, height: 1000),
                                     thickness: 0.5, width: 0.5)
        XCTAssertEqual(swapped.angle, tilted.angle, accuracy: 1e-9)
        XCTAssertEqual(swapped.length, tilted.length, accuracy: 1e-9)
    }

    func testEyePairsJoinIntoPathsAndStayInOrder() {
        var frames: [(t: Double, pairs: [EyeSample])] = []
        for k in 0..<6 {
            let t = Double(k) * 0.1
            var a = EyeSample(t: t, lx: 0.2, ly: 0.3, rx: 0.3, ry: 0.3)
            if k % 2 == 1 { a = EyeSample(t: t, lx: 0.3, ly: 0.3, rx: 0.2, ry: 0.3) }   // the detector swaps them
            let dog = EyeSample(t: t, lx: 0.7, ly: 0.6, rx: 0.76, ry: 0.6)
            frames.append((t, [a, dog]))
        }
        let paths = CensorEyes.link(frames)
        XCTAssertEqual(paths.count, 2)
        let person = paths.first { $0[0].x < 0.5 }!
        XCTAssertEqual(person.count, 6)
        XCTAssertTrue(person.allSatisfy { $0.lx < $0.rx })     // kept in the same order, the bar never flips

        var c = CensorFX()
        c.eyes = true
        c.area = .none
        c.eyeTrack = CensorEyeTrack(file: "a.mov", t0: 0, t1: 1, eyes: paths)
        XCTAssertEqual(c.eyeState(file: "a.mov", t0: 0, t1: 0.5), .ready)
        XCTAssertEqual(c.eyeState(file: "a.mov", t0: 0, t1: 2), .stale)
        XCTAssertEqual(c.eyeBars(at: 0.25, file: "a.mov", size: CGSize(width: 100, height: 100)).count, 2)
        XCTAssertTrue(c.eyeBars(at: 2, file: "a.mov", size: CGSize(width: 100, height: 100)).isEmpty)
        XCTAssertTrue(c.eyeBars(at: 0.25, file: "b.mov", size: CGSize(width: 100, height: 100)).isEmpty)
        XCTAssertFalse(c.coversNothing)
        XCTAssertFalse(c.remembered.eyes)
        XCTAssertNil(c.remembered.eyeTrack)
    }

    // MARK: Export coordinates

    func testAreaInExportPixels() {
        // a face in the top left quarter of a 1920 x 1080 picture, in Core Image pixels (y up)
        let r = CensorGeometry.pixels(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.3), in: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(r.minX, 192, accuracy: 1e-6)
        XCTAssertEqual(r.width, 384, accuracy: 1e-6)
        XCTAssertEqual(r.height, 324, accuracy: 1e-6)
        XCTAssertEqual(r.maxY, 972, accuracy: 1e-6)      // near the top: high y
    }

    /// A phone video is stored turned (portrait shot, landscape pixels): the area drawn on the upright picture must
    /// land on the same spot of the upright export, not on the raw pixels' corner.
    func testAreaLandsUprightOnATurnedVideo() throws {
        let raw = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: 0, y: 0), "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            "inputWidth": 2, "inputSharpness": 1,
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
        var c = CensorFX()
        c.style = .blur
        c.blockSize = 1
        c.feather = 0
        c.area = .rect
        c.box = CensorBox(x: 0, y: 0, w: 0.5, h: 0.4)      // upright top left
        for pref in [CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 100, ty: 0),
                     CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 200),
                     CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 200, ty: 100),
                     .identity] {
            let out = FrameCompositor.censorSource(raw, c, prefTransform: pref, at: 0, file: "a.mov", preview: false)
            XCTAssertEqual(out.extent, raw.extent)
            var up = out.oriented(FrameCompositor.orientation(for: pref))
            up = up.transformed(by: CGAffineTransform(translationX: -up.extent.minX, y: -up.extent.minY))
            let size = up.extent.size
            // the middle of the upright top left area is smooth grey, the bottom right still a sharp checkerboard
            let inside = try pixel(up, x: size.width * 0.25, y: size.height * 0.8)
            let outside = try pixel(up, x: size.width * 0.75 + 0.5, y: size.height * 0.2 + 0.5)
            XCTAssertTrue(inside > 0.2 && inside < 0.8, "covered spot \(inside) for \(pref)")
            XCTAssertTrue(outside < 0.05 || outside > 0.95, "uncovered spot \(outside) for \(pref)")
        }
    }

    private func pixel(_ img: CIImage, x: CGFloat, y: CGFloat) throws -> Double {
        let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: floor(x), y: floor(y), width: 1, height: 1),
                   format: .RGBA8, colorSpace: nil)
        return Double(px[0]) / 255
    }

    // MARK: iOS 1.5 11: Censor Bar, picked target, steady path, eyes only

    func testBarOnlyCensorOpensAsCensorBar() throws {
        let bar = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"mosaic","mosaic":{"area":"none","eyes":true}}"#.utf8))
        XCTAssertEqual(bar.kind, .censorBar)
        XCTAssertTrue(bar.censorRendered!.eyes)
        XCTAssertTrue(bar.censorRendered!.regions(at: 0, file: "a.mov", size: CGSize(width: 100, height: 100)).isEmpty)
        // the bar with faces keeps both in Censor Blur
        let both = try JSONDecoder().decode(ClipFX.self, from: Data(#"{"kind":"mosaic","mosaic":{"area":"none","eyes":true,"faces":true}}"#.utf8))
        XCTAssertEqual(both.kind, .censor)
        XCTAssertTrue(both.censorRendered!.eyes)
        // saved and opened again
        let again = try JSONDecoder().decode(ClipFX.self, from: try JSONEncoder().encode(bar))
        XCTAssertEqual(again.kind, .censorBar)
        let fresh = ClipFX.factory(.censorBar)
        XCTAssertTrue(fresh.censorSettings.eyes)
        XCTAssertEqual(fresh.censorSettings.area, .none)
        // the bar alone, whatever else the settings say
        var mixed = CensorFX()
        mixed.faces = true
        mixed.area = .rect
        XCTAssertTrue(mixed.asBar.onlyBar)
    }

    func testPickedTargetMovesTheAreaWithoutResizing() {
        var c = followed()
        // the target sits on the subject, the area somewhere else (placed at 1 s)
        c.target = CensorBox(x: 0.25, y: 0.25, w: 0.1, h: 0.1)
        c.areaTrack?.box = c.target!
        c.box = CensorBox(x: 0.6, y: 0.6, w: 0.2, h: 0.1)
        c.boxAt = 1
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0, t1: 3), .ready)
        let at3 = c.areaBox(at: 3, file: "a.mov")
        XCTAssertEqual(at3.midX, 0.7 + 0.3, accuracy: 1e-9)
        XCTAssertEqual(at3.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(at3.height, 0.1, accuracy: 1e-9)
        XCTAssertEqual(c.targetBox(at: 3, file: "a.mov")!.midX, 0.6, accuracy: 1e-9)
        // the area placed again at 3 s: nothing to follow again, it rides on from there
        c.box = CensorBox(x: 0.1, y: 0.1, w: 0.2, h: 0.2)
        c.boxAt = 3
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0, t1: 3), .ready)
        XCTAssertEqual(c.areaBox(at: 3, file: "a.mov").midX, 0.2, accuracy: 1e-9)
        XCTAssertEqual(c.areaBox(at: 1, file: "a.mov").midX, 0.2 - 0.3, accuracy: 1e-9)
        // the target moved: follow again
        c.target!.x = 0.4
        XCTAssertEqual(c.areaState(file: "a.mov", t0: 0, t1: 3), .stale)
    }

    func testSteadyPathDropsJumpsAndKeepsTheMove() {
        // a steady move right, the tracker jumping away for one frame and its box breathing
        var p: [TrackSample] = (0..<60).map { k in
            let t = Double(k) / 30
            return TrackSample(t: t, x: 0.2 + 0.3 * t, y: 0.5, w: 0.1 + (k % 2 == 0 ? 0.02 : -0.02), h: 0.1)
        }
        p[30].x = 0.9
        p[30].y = 0.1
        let s = CensorPath.steady(p)
        XCTAssertEqual(s.count, p.count)
        XCTAssertEqual(s[30].x, 0.2 + 0.3, accuracy: 0.01)
        XCTAssertEqual(s[30].y, 0.5, accuracy: 0.01)
        XCTAssertEqual(s[45].x, 0.2 + 0.3 * 1.5, accuracy: 0.01)
        XCTAssertEqual(s[20].w, 0.1, accuracy: 0.005)
        XCTAssertEqual(s.first!.t, 0)
    }

    func testBlurOnlyTheEyes() {
        var c = CensorFX()
        c.area = .none
        c.eyeBlur = true
        c.eyeTrack = CensorEyeTrack(file: "a.mov", t0: 0, t1: 2, eyes: [
            [EyeSample(t: 0, lx: 0.45, ly: 0.4, rx: 0.55, ry: 0.4), EyeSample(t: 2, lx: 0.45, ly: 0.4, rx: 0.55, ry: 0.4)],
        ])
        XCTAssertFalse(c.coversNothing)
        let size = CGSize(width: 1000, height: 500)
        let r = c.regions(at: 1, file: "a.mov", size: size)
        XCTAssertEqual(r.count, 1)
        XCTAssertTrue(r[0].ellipse)
        XCTAssertEqual(r[0].rect.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(r[0].rect.midY, 0.4, accuracy: 1e-9)
        XCTAssertEqual(r[0].rect.width, 0.24, accuracy: 1e-6)           // 2.4 times the eyes' distance
        XCTAssertEqual(r[0].rect.height * 500, 110, accuracy: 1e-6)     // 1.1 times it, in pixels
        XCTAssertTrue(c.eyeBars(at: 1, file: "a.mov", size: size).isEmpty)   // no bar
        XCTAssertTrue(c.regions(at: 1, file: "b.mov", size: size).isEmpty)
    }
}
